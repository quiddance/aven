//! Synchronous synthetic Settings exchange with the Swift owner. No native windows.
use aven_desktop_identity::Id;
use aven_settings_view::general::{GeneralPane, Heading, OptionalGroups, Sessions};
use aven_settings_view::header::{Choice, TransientSearch, WindowsHeader};
use aven_settings_view::site_list::{Platform, SiteList};
use eidos::{eidos_ui_event, Bytes, Ui};
#[path = "../tests/support/menus.rs"]
mod menus;
use std::io::{self, BufRead, Read, Write};
#[path = "../tests/support/reveal.rs"]
mod reveal;

fn line() -> String {
    let mut data = String::new();
    io::stdin().lock().take(32769).read_line(&mut data).unwrap();
    assert_eq!(data.pop(), Some('\n'));
    data
}

fn emit(event: &[u8]) {
    let mut out = io::stdout().lock();
    out.write_all(event).unwrap();
    out.write_all(b"\n").unwrap();
    out.flush().unwrap();
}

fn click(ui: &mut Ui, id: u32) -> bool {
    // SAFETY: The synthetic root and empty payload outlive synchronous dispatch.
    unsafe { eidos_ui_event(ui, id, 0, Bytes::default(), 0) == 1 }
}

fn composition(ui: &mut Ui, field: u32, active: bool) {
    // SAFETY: synchronous input-method state on the live field.
    assert_eq!(
        unsafe { eidos_ui_event(ui, field, 14, Bytes::default(), u8::from(active)) },
        1
    );
}

fn edit(ui: &mut Ui, field: u32, text: &str) {
    let bytes = Bytes {
        data: text.as_ptr(),
        len: text.len(),
    };
    // SAFETY: the synthetic input and text are live throughout synchronous dispatch.
    assert_eq!(unsafe { eidos_ui_event(ui, field, 1, bytes, 0) }, 1);
}

fn sites(windows: bool) {
    let mut ui = Ui::new("Site Transparency", "space.aven.component", 640., 480.);
    let platform = if windows {
        Platform::Windows
    } else {
        Platform::Mac
    };
    let mut pane = SiteList::mount(
        &mut ui,
        &line(),
        platform,
        |generation, text| {
            assert_eq!((generation, text.as_str()), (1, "unmatched"));
            emit(b"filtered");
            true
        },
        |_, action| emit(action),
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let node = |ui: &Ui, name: &str| {
        ui.inspect()
            .into_iter()
            .find(|n| n.label == name || n.text == name)
            .unwrap()
            .id
    };
    let mut revision = 0;
    let mut publish = |generation| {
        revision += 1;
        let frame = line();
        assert!(!frame.contains("private-style") && !frame.contains("current.invalid"));
        assert!(pane.apply(generation, revision, Some(frame.as_bytes())));
    };
    publish(0);
    let label = if windows {
        "Search site transparency rules"
    } else {
        "Find a supported or custom site"
    };
    let field = node(&ui, label);
    let row = node(
        &ui,
        if windows {
            "alpha.invalid · Custom"
        } else {
            "Edit transparency for alpha.invalid"
        },
    );
    assert!(click(&mut ui, row));
    if windows {
        publish(0);
        assert!(!click(&mut ui, row));
        let selected = node(&ui, "Edit Selected Site");
        assert!(click(&mut ui, selected));
    }
    publish(0);
    assert!(!click(&mut ui, row));
    let current = node(
        &ui,
        if windows {
            "Edit Current Site"
        } else {
            "Edit Current Site…"
        },
    );
    assert!(click(&mut ui, current));
    publish(0);
    let stale = node(
        &ui,
        if windows {
            "beta.invalid"
        } else {
            "Edit transparency for beta.invalid"
        },
    );
    let value = b"unmatched";
    let bytes = Bytes {
        data: value.as_ptr(),
        len: value.len(),
    };
    // SAFETY: the owned field and fixture buffer outlive this synchronous committed edit.
    assert_eq!(unsafe { eidos_ui_event(&mut ui, field, 1, bytes, 0) }, 1);
    publish(1);
    assert_eq!(node(&ui, label), field);
    assert!(!click(&mut ui, stale));
    node(&ui, "No sites found");
    let add = node(&ui, if windows { "Add Site" } else { "Add Site…" });
    assert!(click(&mut ui, add));
}

fn default_button(ui: &Ui, windows: bool) -> u32 {
    let nodes = ui.inspect();
    assert_eq!(
        nodes
            .iter()
            .any(|n| n.text == "Aven opens HTTP links. Choose Aven for HTTPS in Windows Settings."),
        windows
    );
    assert!(!nodes
        .iter()
        .any(|n| n.text == "Aven is your default browser for HTTP and HTTPS links."));
    nodes
        .iter()
        .find(|n| n.label == "Make Aven the default browser")
        .unwrap()
        .id
}

// Synthetic layout callback. Search and preference groups have independent leases.
fn general_pane(window: &str, windows: bool) {
    let mut ui = Ui::new("General", "space.aven.component", 480., 240.);
    let id = || Id::try_from(line()).unwrap();
    let sessions = Sessions::new(id(), id(), id())
        .unwrap()
        .with_default_browser(id())
        .unwrap()
        .with_transparency(id())
        .unwrap()
        .with_updates(id())
        .unwrap();
    let window = Id::try_from(window.to_owned()).unwrap();
    let mut pane = GeneralPane::mount(&mut ui, &window, sessions, |_| {}, emit);
    ui.on_snapshot(|_| Ok(()));
    let snapshot = |pane: &mut GeneralPane, revision| {
        let frames = [line(), line(), line()];
        let browser = line();
        let transparency = line();
        let updates = line();
        assert!(pane.publish(
            revision,
            frames.each_ref().map(|s| s.as_bytes()),
            OptionalGroups {
                default_browser: Some(browser.as_bytes()),
                transparency: Some(transparency.as_bytes()),
                updates: Some(updates.as_bytes()),
            }
        ));
    };
    snapshot(&mut pane, 1);
    let ids = menus::menus(&mut ui, [0, 1, 1]);
    let nodes = ui.inspect();
    let headings: Vec<_> = nodes
        .iter()
        .filter(|n| {
            matches!(
                n.text.as_str(),
                "Startup"
                    | "Default browser"
                    | "Sidebar and address bar"
                    | "Address bar"
                    | "Tab switcher"
                    | "Web transparency"
                    | "Updates"
            )
        })
        .collect();
    assert_eq!(headings.len(), 6);
    assert!(reveal::requests(&mut ui).is_empty());
    for heading in &headings {
        emit(heading.text.as_bytes());
    }
    let index = line().parse::<usize>().unwrap();
    assert_eq!(headings[index].text, "Tab switcher");
    let heading = || {
        [
            Heading::Startup,
            Heading::DefaultBrowser,
            Heading::Sidebar,
            Heading::Switcher,
            Heading::Transparency,
            Heading::Updates,
        ]
        .into_iter()
        .nth(index)
        .unwrap()
    };
    assert!(pane.reveal(1, heading()));
    assert!(!pane.reveal(1, heading()));
    let target = reveal::target(&ui, "Tab switcher");
    assert_eq!(target.0, headings[index].id);
    assert_eq!(reveal::requests(&mut ui), [target]);
    assert!(reveal::requests(&mut ui).is_empty());
    assert!(menus::pick(&mut ui, ids[0], 1));
    snapshot(&mut pane, 2);
    let updated = menus::menus(&mut ui, [1, 1, 1]);
    assert!(!menus::pick(&mut ui, ids[0], 0));
    assert!(!pane.reveal(1, Heading::Switcher));
    assert!(reveal::requests(&mut ui).is_empty());
    emit(b"refreshed");
    assert!(line().is_empty());
    pane.clear(3);
    assert!(!menus::pick(&mut ui, updated[0], 0));
    assert!(!pane.reveal(2, Heading::Startup));
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label.is_empty() && n.text.is_empty()));
    snapshot(&mut pane, 4);
    menus::menus(&mut ui, [1, 1, 1]);
    emit(b"restored");
    let button = default_button(&ui, windows);
    assert!(click(&mut ui, button));
    assert!(!click(&mut ui, button));
    snapshot(&mut pane, 5);
    menus::menus(&mut ui, [1, 1, 1]);
    assert_ne!(default_button(&ui, windows), button);
    assert!(!click(&mut ui, button));
    emit(b"unchanged");

    let controls = |ui: &Ui| {
        let nodes = ui.inspect();
        let toggle = nodes
            .iter()
            .find(|n| n.label == "Make supported websites transparent")
            .unwrap();
        let sites = nodes
            .iter()
            .find(|n| n.text == "Site Transparency")
            .unwrap();
        (toggle.id, sites.id)
    };
    let (toggle, stale) = controls(&ui);
    // SAFETY: this synthetic UI owns the switch and consumes the event synchronously.
    assert_eq!(
        unsafe { eidos_ui_event(&mut ui, toggle, 2, Bytes::default(), 1) },
        1
    );
    assert!(!click(&mut ui, stale));
    snapshot(&mut pane, 6);
    assert!(!click(&mut ui, stale));
    let (_, launcher) = controls(&ui);
    assert!(click(&mut ui, launcher));
    assert!(!click(&mut ui, launcher));
    sites(windows);
    snapshot(&mut pane, 7);
    assert!(!click(&mut ui, launcher));
    assert_ne!(controls(&ui).1, launcher);
    assert!(pane.reveal(7, Heading::Transparency));
    let target = reveal::target(&ui, "Web transparency");
    assert_eq!(reveal::requests(&mut ui), [target]);
    emit(b"returned");

    let id = |ui: &Ui, label: &str| {
        ui.inspect()
            .into_iter()
            .find(|n| n.label == label)
            .map(|n| n.id)
    };
    let switch = id(&ui, "Download updates automatically").unwrap();
    // SAFETY: synchronous input on the synthetic switch without text.
    assert_eq!(
        unsafe { eidos_ui_event(&mut ui, switch, 2, Bytes::default(), 0) },
        1
    );
    snapshot(&mut pane, 8);
    let check = id(&ui, "Check for updates");
    let restart = "Restart to update Aven";
    assert!(id(&ui, restart).is_none());
    assert_eq!(check.is_some(), windows);
    if let Some(button) = check {
        assert!(click(&mut ui, button));
        assert!(!click(&mut ui, button));
        snapshot(&mut pane, 9);
        assert!(!click(&mut ui, button));
        assert!(id(&ui, "Check for updates").is_none());
        assert!(ui.inspect().iter().any(|n| n.text == "Ready"));
        let ready = id(&ui, restart).unwrap();
        assert!(click(&mut ui, ready));
        assert!(!click(&mut ui, ready));
    }
    emit(b"updates verified");
    drop(pane);
    preferences_window(&window, windows);
}

fn website_rules(window: &Id) {
    use aven_settings_view::website_rules::WebsiteRules;
    let mut ui = Ui::new("Website Profiles", "space.aven.component", 580., 430.);
    let validate = |revision: u64, profile: usize, text: &str| {
        let request = serde_json::json!({"revision": revision, "profile": profile, "text": text});
        emit(request.to_string().as_bytes());
        let token = line().parse::<u64>().unwrap();
        (token != 0).then_some(token)
    };
    let mut rules = WebsiteRules::mount(&mut ui, window.as_str(), &line(), validate, emit).unwrap();
    ui.on_snapshot(|_| Ok(()));
    let id = |ui: &Ui, label: &str| {
        ui.inspect()
            .iter()
            .find(|n| n.label == label)
            .unwrap_or_else(|| panic!("Missing {label}"))
            .id
    };
    let mut retired = None;
    for revision in 1..=7 {
        assert!(rules.apply(revision, Some(line().as_bytes())));
        if let Some(stale) = retired {
            assert!(!click(&mut ui, stale));
        }
        if revision == 4 || revision == 5 {
            let field = id(&ui, "Website host");
            let add = id(&ui, "Add");
            let profile = id(&ui, "Profile");
            assert!(!click(&mut ui, add));

            if revision == 4 {
                assert!(ui
                    .inspect()
                    .iter()
                    .any(|n| n.text == "No website profiles assigned"));
                edit(&mut ui, field, "chromewebstore.google.com");
                assert!(!click(&mut ui, add));
                edit(&mut ui, field, "https://NEW.example/path");
                assert!(menus::pick(&mut ui, profile, 1));
                // Start composing without changing the already approved text.
                // The next actual action must still be the original Add.
                composition(&mut ui, field, true);
                assert!(!click(&mut ui, add));
                composition(&mut ui, field, false);
                assert_eq!(field, id(&ui, "Website host"));
                assert!(click(&mut ui, add));
            } else {
                edit(&mut ui, field, "new.example");
                assert!(menus::pick(&mut ui, profile, 0));
                // SAFETY: submit carries no text and targets the same live field.
                assert_eq!(
                    unsafe { eidos_ui_event(&mut ui, field, 3, Bytes::default(), 0) },
                    1
                );
            }
            retired = Some(add);
        } else if revision == 7 {
            assert!(ui
                .inspect()
                .iter()
                .any(|n| n.text == "No website profiles assigned"));
            let done = id(&ui, "Done");
            assert!(click(&mut ui, done));
            assert!(!rules.apply(8, None));
            assert!(!ui
                .inspect()
                .iter()
                .any(|n| n.label == "Done" || n.text == "No website profiles assigned"));
            assert!(!click(&mut ui, done));
        } else {
            let host = match revision {
                3 => "z.example",
                6 => "new.example",
                _ => "a.example",
            };
            let remove = id(&ui, &format!("Remove rule for {host}"));
            if revision == 1 {
                let picker = id(&ui, "Profile for a.example");
                assert!(menus::pick(&mut ui, picker, 0));
            } else {
                assert!(click(&mut ui, remove));
            }
            retired = Some(remove);
        }
    }
    emit(b"website rules verified");
}

fn shows(ui: &Ui, text: &str) -> bool {
    ui.inspect().iter().any(|n| n.text == text)
}

fn traffic(window: &Id) {
    use aven_settings_view::traffic::TrafficControl;
    let mut ui = Ui::new("Traffic Control", "space.aven.component", 760., 530.);
    let preview = |revision: u64, text: &str| {
        emit(
            serde_json::json!({"revision":revision, "text":text})
                .to_string()
                .as_bytes(),
        );
        serde_json::from_str::<Option<String>>(&line()).unwrap()
    };
    let pattern = |revision: u64, row: usize, text: &str| {
        emit(
            serde_json::json!({"revision": revision, "row": row, "text": text})
                .to_string()
                .as_bytes(),
        );
        serde_json::from_str::<Option<(bool, bool)>>(&line()).unwrap()
    };
    let mut view =
        TrafficControl::mount(&mut ui, window.as_str(), &line(), preview, pattern, emit).unwrap();
    ui.on_snapshot(|_| Ok(()));
    let mut retired = None;
    for revision in 1..=8 {
        assert!(view.apply(revision, Some(line().as_bytes())));
        if let Some(stale) = retired {
            assert!(!click(&mut ui, stale));
        }
        let nodes = ui.inspect();
        let id = |label: &str, index: usize| {
            nodes
                .iter()
                .filter(|n| n.label == label)
                .nth(index)
                .unwrap_or_else(|| panic!("Missing {label} at {index}"))
                .id
        };
        let test = id("Test a URL…", 0);

        if revision == 1 {
            edit(&mut ui, test, "https://first.example/path");
            assert!(shows(&ui, "Opens in Personal"));
            let pattern = id("Pattern", 0);
            edit(&mut ui, pattern, "");
            assert!(!click(&mut ui, id("Save", 0)));
            assert!(shows(&ui, "Opens in Glance"));
            edit(&mut ui, pattern, "updated.example");
            edit(&mut ui, test, "https://updated.example/path");
            assert!(shows(&ui, "Opens in Personal"));
            assert!(ui
                .inspect()
                .iter()
                .any(|n| n.id == pattern && n.label == "Pattern"));
            edit(&mut ui, test, "invalid");
            assert!(!ui.inspect().iter().any(|n| n.text.starts_with("Opens in ")));
            edit(&mut ui, test, "https://unmatched.invalid/");
            assert!(ui
                .inspect()
                .iter()
                .any(|n| n.id == test && n.label == "Test a URL…"));
        }
        assert!(shows(
            &ui,
            if revision < 5 {
                "Opens in Glance"
            } else {
                "Opens in Current Space"
            }
        ));
        let target = match revision {
            1 => id("Move Rule Down", 0),
            2 => id("Add Rule", 0),
            3 => {
                assert!(!click(&mut ui, id("Save", 0)));
                id("Remove Rule", 2)
            }
            4 => id("Default destination", 0),
            5 => id("Match", 0),
            6 => id("Space", 1),
            7 => {
                edit(&mut ui, test, "https://updated.example/path");
                assert!(shows(&ui, "Opens in Personal"));
                id("Enabled", 1)
            }
            _ => id("Save", 0),
        };
        match revision {
            4 | 6 => assert!(menus::pick(&mut ui, target, 1)),
            5 => assert!(menus::pick(&mut ui, target, 0)),
            _ => assert!(click(&mut ui, target)),
        }
        retired = Some(id("Cancel", 0));
    }
    assert!(!view.apply(9, None));
    assert!(!click(&mut ui, retired.unwrap()));
    emit(b"traffic verified");
}

#[path = "../tests/support/profile_menu.rs"]
mod profile_menu;

fn accept_confirmation(ui: &mut Ui, prompt: impl Sized, action: &str) {
    let button = ui
        .inspect()
        .into_iter()
        .find(|n| n.kind == 3 && n.text == action)
        .unwrap()
        .id;
    assert!(click(ui, button));
    drop(prompt);
    assert!(!click(ui, button));
}

fn space_profile(windows: bool) {
    use aven_settings_view::space_profile::SpaceProfile;
    for action in [2, 3] {
        let mut ui = Ui::new("Space", "space.aven.component", 240., 60.);
        let mut view = SpaceProfile::mount(&mut ui, &line(), emit).unwrap();
        ui.on_snapshot(|_| Ok(()));
        assert!(view.apply(1, Some(line().as_bytes())));
        let menu = profile_menu::open_named(&mut ui, "Set Profile");
        profile_menu::invoke(&mut ui, &menu, action);
        if action == 3 {
            name_editor(windows, NameForm::AssignedProfile);
        }
    }
    name_editor(windows, NameForm::Folder);
    use aven_settings_view::pinned_url_menu::PinnedURLMenu;
    for action in [1, 2] {
        let mut ui = Ui::new("Pin", "space.aven.component", 240., 60.);
        let mut view = PinnedURLMenu::mount(&mut ui, &line(), emit).unwrap();
        ui.on_snapshot(|_| Ok(()));
        let frame = line();
        assert!(!frame.contains(".invalid"));
        assert!(view.apply(1, Some(frame.as_bytes())));
        let menu = profile_menu::open_named(&mut ui, "Edit Pinned Page");
        profile_menu::invoke(&mut ui, &menu, action);
        if action == 2 {
            name_editor(windows, NameForm::PinnedUrl);
        }
    }
    use aven_settings_view::website_profile_menu::WebsiteProfileMenu;
    let mut ui = Ui::new("Row", "space.aven.component", 240., 60.);
    let mut view = WebsiteProfileMenu::mount(&mut ui, &line(), emit).unwrap();
    ui.on_snapshot(|_| Ok(()));
    let frame = line();
    assert!(!frame.contains(".invalid"));
    assert!(view.apply(1, Some(frame.as_bytes())));
    let menu = profile_menu::open_named(&mut ui, "Website Profile");
    // No Website Rule, followed by two identically named profiles.
    profile_menu::invoke(&mut ui, &menu, 3);

    use aven_settings_view::move_menu::MoveMenu;
    for choice in [1, 3] {
        let mut ui = Ui::new("Tab", "space.aven.component", 240., 60.);
        let mut view = MoveMenu::mount(&mut ui, &line(), emit).unwrap();
        ui.on_snapshot(|_| Ok(()));
        let frame = line();
        assert!(!frame.contains(".invalid"));
        assert!(view.apply(1, Some(frame.as_bytes())));
        let menu = profile_menu::open_named(&mut ui, "Move to");
        profile_menu::invoke(&mut ui, &menu, choice);
    }
    glance_promotion();
    glance_header(windows);
}

fn glance_header(windows: bool) {
    use aven_settings_view::glance::{GlanceHeader, Host};
    let host = if windows { Host::Windows } else { Host::Mac };
    for edit in [true, false] {
        let mut ui = Ui::new("Glance", "space.aven.component", 860., 60.);
        let mut header = GlanceHeader::mount(&mut ui, host, &line(), &line(), emit).unwrap();
        ui.on_snapshot(|_| Ok(()));
        let frame = line();
        assert!(!frame.contains("synthetic") && !frame.contains("https://"));
        assert!(header.apply(1, Some(frame.as_bytes())));
        let name = match (windows, edit) {
            (false, _) => "Address bar",
            (true, true) => "glance.invalid",
            (true, false) => "Not secure, glance.invalid",
        };
        let control = |label: &str| {
            ui.inspect()
                .into_iter()
                .find(|n| n.kind == 15 && n.label.starts_with(label))
                .unwrap()
                .id
        };
        let address = control(name);
        let primary = control("Open in ");
        assert!(ui.inspect().iter().any(|n| n.text == "glance.invalid"));
        if edit {
            assert!(click(&mut ui, address));
        } else {
            let menu = profile_menu::open_named(&mut ui, "Choose Space");
            profile_menu::invoke(&mut ui, &menu, 2);
        }
        assert!(!click(&mut ui, primary));
        assert!(!click(&mut ui, address));
    }
}

fn glance_promotion() {
    use aven_settings_view::glance::Glance;
    for primary in [true, false] {
        let mut ui = Ui::new("Glance", "space.aven.component", 320., 60.);
        let mut view = Glance::mount(&mut ui, &line(), emit).unwrap();
        ui.on_snapshot(|_| Ok(()));
        let frame = line();
        assert!(!frame.contains("glance.invalid"));
        assert!(view.apply(1, Some(frame.as_bytes())));
        let button = ui
            .inspect()
            .into_iter()
            .find(|node| node.kind == 15 && node.label.starts_with("Open in "))
            .unwrap()
            .id;
        if primary {
            assert!(click(&mut ui, button));
        } else {
            // The target labels are identical. Only the second row selects the other Space.
            let menu = profile_menu::open_named(&mut ui, "Choose Space");
            profile_menu::invoke(&mut ui, &menu, 2);
        }
        assert!(!click(&mut ui, button));
    }
}

#[derive(Clone, Copy, PartialEq)]
enum NameForm {
    Profile,
    ProfileIcons,
    ProfileEmoji,
    EditProfile,
    Space,
    SpaceIcons,
    AssignedProfile,
    Folder,
    PinnedUrl,
}

fn name_editor(windows: bool, purpose: NameForm) {
    use aven_settings_view::profile_editor::ProfileEditor;
    let emoji = purpose == NameForm::ProfileEmoji;
    let icons = purpose == NameForm::ProfileIcons;
    let space_icons = purpose == NameForm::SpaceIcons;
    let space = purpose == NameForm::Space || space_icons;
    let pin = purpose == NameForm::PinnedUrl;
    let primary = match purpose {
        NameForm::Profile | NameForm::ProfileIcons | NameForm::ProfileEmoji => "Create Profile",
        NameForm::EditProfile | NameForm::PinnedUrl => "Save",
        _ => "Create",
    };
    let mut ui = Ui::new("Name", "space.aven.component", 460., 400.);
    let validate = |revision: u64, name: &str| {
        emit(
            serde_json::json!({"revision": revision, "name": name})
                .to_string()
                .as_bytes(),
        );
        serde_json::from_str(&line()).unwrap()
    };
    let validate_space =
        |revision: u64, name: &str, selected: usize, new_name: &str, preset: Option<i32>| {
            let mut draft = serde_json::json!({
                "revision": revision, "name": name, "selected": selected, "newName": new_name,
            });
            if let Some(index) = preset {
                draft["preset"] = index.into();
            }
            emit(draft.to_string().as_bytes());
            serde_json::from_str(&line()).unwrap()
        };
    let mut editor = if emoji {
        ProfileEditor::mount_with_emoji(
            &mut ui,
            &line(),
            |_| true,
            |raw| {
                emit(&serde_json::to_vec(raw).unwrap());
                serde_json::from_str(&line()).unwrap()
            },
            |revision, name, preset, emoji| {
                let draft = serde_json::json!({
                    "revision":revision, "name":name, "preset":preset, "emoji":emoji
                });
                emit(draft.to_string().as_bytes());
                serde_json::from_str(&line()).unwrap()
            },
            emit,
        )
    } else if icons {
        ProfileEditor::mount_with_icons(
            &mut ui,
            &line(),
            |_| true,
            |revision, name, preset| {
                let draft =
                    serde_json::json!({"revision": revision, "name": name, "preset": preset});
                emit(draft.to_string().as_bytes());
                serde_json::from_str(&line()).unwrap()
            },
            emit,
        )
    } else if space_icons {
        ProfileEditor::mount_new_space_with_icons(
            &mut ui,
            &line(),
            |_| true,
            move |revision, name, selected, new_name, preset| {
                validate_space(revision, name, selected, new_name, Some(preset))
            },
            emit,
        )
    } else if space {
        ProfileEditor::mount_new_space(
            &mut ui,
            &line(),
            move |revision, name, selected, new_name| {
                validate_space(revision, name, selected, new_name, None)
            },
            emit,
        )
    } else if pin {
        ProfileEditor::mount_pinned_url(&mut ui, &line(), validate, emit)
    } else if purpose == NameForm::Folder {
        ProfileEditor::mount_new_folder(&mut ui, &line(), validate, emit)
    } else if purpose == NameForm::AssignedProfile {
        ProfileEditor::mount_assigned_profile(&mut ui, &line(), validate, emit)
    } else {
        ProfileEditor::mount(&mut ui, &line(), validate, emit)
    }
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let field = if pin {
        if windows {
            "Saved URL"
        } else {
            "Name or URL"
        }
    } else if windows
        && matches!(
            purpose,
            NameForm::Profile
                | NameForm::EditProfile
                | NameForm::ProfileIcons
                | NameForm::ProfileEmoji
        )
    {
        "Profile name"
    } else {
        "Name"
    };
    let button = |ui: &Ui, text: &str| {
        ui.inspect()
            .into_iter()
            .find(|n| n.kind == 3 && n.text == text)
            .unwrap()
            .id
    };
    assert!(editor.apply(1, Some(line().as_bytes())));
    let original = button(&ui, primary);
    let name = ui.inspect().into_iter().find(|n| n.label == field).unwrap();
    assert_eq!(name.text.is_empty(), primary != "Save");
    let draft = if pin {
        assert_eq!(name.text, "https://saved.invalid/start");
        edit(&mut ui, name.id, "not an address");
        assert!(click(&mut ui, original));
        let error = if windows {
            "Enter a full address, such as https://example.com."
        } else {
            "Enter a valid browser address."
        };
        assert!(ui.inspect().iter().any(|n| n.text == error));
        " https://edited.invalid/path "
    } else {
        edit(&mut ui, name.id, "  ");
        assert!(!click(&mut ui, original));
        " Atlas "
    };
    edit(&mut ui, name.id, draft);
    composition(&mut ui, name.id, true);
    assert!(!click(&mut ui, original));
    composition(&mut ui, name.id, false);
    let control = |ui: &Ui, label: &str| {
        ui.inspect()
            .into_iter()
            .find(|n| n.label == label)
            .unwrap()
            .id
    };
    if space_icons {
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == "Home" && n.kind == 15));
        let toggle = control(&ui, "Choose Space icon");
        assert!(click(&mut ui, toggle));
    }
    const CUSTOM: &str = "👩🏽‍🚀";
    if emoji {
        let field = control(&ui, "Emoji");
        composition(&mut ui, field, true);
        assert!(!click(&mut ui, original));
        composition(&mut ui, field, false);
        edit(&mut ui, field, "👩🏽‍🚀x");
        if windows {
            assert!(!click(&mut ui, original));
            edit(&mut ui, field, CUSTOM);
        }
    }
    if icons || space_icons {
        let home = control(&ui, "Home");
        assert!(click(&mut ui, home));
    }
    if space {
        let profile = control(&ui, "Profile");
        assert!(menus::pick(&mut ui, profile, 2));
        assert!(!click(&mut ui, original));
        let inline = control(&ui, "Profile name");
        edit(&mut ui, inline, "  Studio  ");
        composition(&mut ui, inline, true);
        assert!(!click(&mut ui, original));
        composition(&mut ui, inline, false);
        assert!(menus::pick(&mut ui, profile, 1));
    }
    assert!(click(&mut ui, original));
    if !windows && (pin || matches!(purpose, NameForm::AssignedProfile | NameForm::Folder)) {
        drop(editor);
        assert!(!click(&mut ui, original));
        assert!(!ui.inspect().iter().any(|n| n.label == field));
        return;
    }
    let retry_frame = |revision| {
        let data = line();
        if emoji {
            let value = serde_json::from_str::<serde_json::Value>(&data).unwrap();
            let expected = if revision == 2 { (-1, CUSTOM) } else { (1, "") };
            assert_eq!(
                value["icons"],
                serde_json::json!({"selected":expected.0, "emoji":expected.1})
            );
        }
        if icons || space_icons {
            let value = serde_json::from_str::<serde_json::Value>(&data).unwrap();
            let expected = if !windows || revision == 2 {
                1
            } else if space_icons {
                0
            } else {
                -2
            };
            assert_eq!(value["icons"]["selected"], expected);
        }
        data
    };
    assert!(editor.apply(2, Some(retry_frame(2).as_bytes())));
    assert!(!click(&mut ui, original));
    assert!(ui
        .inspect()
        .iter()
        .any(|n| n.label == field && n.text == draft));
    if space_icons {
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == "Home" && n.kind == 15));
    }
    if windows && (icons || space_icons) {
        if space_icons {
            let toggle = control(&ui, "Choose Space icon");
            assert!(click(&mut ui, toggle));
        }
        let reset = button(&ui, "Use Default");
        assert!(click(&mut ui, reset));
    }
    if space {
        let profile = control(&ui, "Profile");
        assert!(menus::pick(&mut ui, profile, 2));
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.label == "Profile name" && n.text == "  Studio  "));
        let create = button(&ui, primary);
        assert!(click(&mut ui, create));
        assert!(editor.apply(3, Some(retry_frame(3).as_bytes())));
        assert!(!menus::pick(&mut ui, profile, 0));
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.label == "Profile name" && n.text == "  Studio  "));
    }
    if emoji {
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.label == "Emoji" && n.text == CUSTOM));
        let home = control(&ui, "Home");
        assert!(click(&mut ui, home));
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.label == "Emoji" && n.text.is_empty()));
    }
    if icons || emoji {
        let retry = button(&ui, primary);
        assert!(click(&mut ui, retry));
        assert!(editor.apply(3, Some(retry_frame(3).as_bytes())));
        assert!(!click(&mut ui, retry));
    }
    let cancel = button(&ui, "Cancel");
    let retry = button(&ui, primary);
    if purpose == NameForm::EditProfile {
        emit(b"withdraw");
        assert_eq!(line(), "retired");
    } else {
        assert!(click(&mut ui, cancel));
    }
    drop(editor);
    assert!(!ui
        .inspect()
        .iter()
        .any(|n| n.label == field || n.text == draft));
    assert!(!click(&mut ui, retry));
    assert!(!click(&mut ui, cancel));
}

fn preferences_window(window: &Id, windows: bool) {
    use aven_settings_view::panes::{Pane, PaneSessions, SettingsPanes};
    let id = || Id::try_from(line()).unwrap();
    let mut ui = Ui::new("Settings", "space.aven.component", 880., 720.);
    let navigation = id();
    let sessions = Sessions::new(id(), id(), id()).unwrap();
    let validate = |revision: u64, name: &str, query: &str| {
        emit(
            serde_json::json!({"revision":revision, "name":name,"queryURL":query})
                .to_string()
                .as_bytes(),
        );
        let result: serde_json::Value = serde_json::from_str(&line()).unwrap();
        Some((result["token"].as_u64()?, result["duplicate"].as_bool()?))
    };
    use aven_settings_view::protection::SiteValidation;
    let site = |revision: u64, text: &str| {
        emit(
            serde_json::json!({"revision":revision, "text":text})
                .to_string()
                .as_bytes(),
        );
        Some(match line().as_str() {
            "invalid" => SiteValidation::Invalid,
            reply => SiteValidation::Ready(reply.parse().unwrap()),
        })
    };
    let mut view = SettingsPanes::mount_with_validators(
        &mut ui,
        window,
        PaneSessions {
            navigation,
            general: sessions,
            links: id(),
            profiles: id(),
            autofill: id(),
            shortcuts: id(),
            protection: id(),
        },
        Some(&id()),
        Some(std::rc::Rc::new(validate)),
        Some(std::rc::Rc::new(site)),
        emit,
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let node = |ui: &Ui, name: &str| {
        ui.inspect()
            .into_iter()
            .find(|n| n.label == name || (n.kind == 3 && n.text == name))
            .unwrap_or_else(|| panic!("Missing {name}"))
            .id
    };
    let general = |view: &mut SettingsPanes, revision, delivery| {
        let nav = line();
        let groups = [line(), line(), line()];
        assert!(view.present(
            delivery,
            nav.as_bytes(),
            Pane::General {
                revision,
                groups: groups.each_ref().map(|g| g.as_bytes()),
                extra: OptionalGroups::default(),
            }
        ));
    };
    let mut delivery = 0u64;
    let mut next_delivery = || {
        delivery += 1;
        delivery
    };
    general(&mut view, 1, next_delivery());
    let old = node(&ui, "View");
    let links = node(&ui, "Links");
    assert!(click(&mut ui, links));
    let shift = if windows {
        "Shift-click opens Quick View"
    } else {
        "Open Quick View when clicking links with Shift held"
    };
    let mut retired = None;
    for revision in 1..=7 {
        let nav = line();
        let frame = line();
        assert!(view.present(
            next_delivery(),
            nav.as_bytes(),
            Pane::Links {
                revision,
                frame: frame.as_bytes()
            }
        ));
        assert_eq!(links, node(&ui, "Links"));
        assert!(!menus::pick(&mut ui, old, 1));
        let toggle = node(&ui, shift);
        if let Some(stale) = retired {
            assert!(!click(&mut ui, stale));
        }
        match revision {
            1 => {
                let button = node(&ui, "Open Glance");
                assert!(click(&mut ui, button));
                retired = Some(button);
            }
            2 => {
                let menu = node(&ui, "Archive inactive Glance windows after");
                assert!(menus::pick(&mut ui, menu, 4));
            }
            3 => {
                let menu = node(&ui, "Preview links on hover");
                assert!(menus::pick(&mut ui, menu, 1));
            }
            4 => {
                // SAFETY: switch dispatch is synchronous and has no text payload.
                assert_eq!(
                    unsafe { eidos_ui_event(&mut ui, toggle, 2, Bytes::default(), 0) },
                    1
                );
            }
            5 | 6 => {
                let name = match (windows, revision) {
                    (true, 5) => "Website Profiles",
                    (true, _) => "Manage Traffic Control",
                    (false, 5) => "Website Profiles…",
                    _ => "Traffic Control…",
                };
                let button = node(&ui, name);
                assert!(click(&mut ui, button));
                retired = Some(button);
                if revision == 5 {
                    website_rules(window);
                } else {
                    traffic(window);
                }
            }
            _ => {
                assert!(!ui.inspect().iter().any(|n| matches!(
                    n.label.as_str(),
                    "Website Profiles"
                        | "Manage Traffic Control"
                        | "Website Profiles…"
                        | "Traffic Control…"
                )));
                assert!(!ui
                    .inspect()
                    .iter()
                    .any(|n| n.label == "Open Glance" || n.text == "Open Glance"));
                let back = node(&ui, "General");
                assert!(click(&mut ui, back));
                general(&mut view, 2, next_delivery());
                assert!(ui.inspect().iter().any(|n| n.text == "Startup"));
                assert!(!ui.inspect().iter().any(|n| n.label == shift));
                // SAFETY: a stale switch ID can be dispatched to this still-live root.
                assert_eq!(
                    unsafe { eidos_ui_event(&mut ui, toggle, 2, Bytes::default(), 1) },
                    0
                );
            }
        }
    }
    emit(b"links verified");
    let profiles = node(&ui, "Profiles");
    assert!(click(&mut ui, profiles));
    let mut old_folder = None;
    let mut old_engine = None;
    let mut old_remove = None;
    let mut old_add = None;
    let mut last_picker = None;
    for revision in 1..=15 {
        let nav = line();
        let header = line();
        let frame = line();
        assert!(view.present(
            next_delivery(),
            nav.as_bytes(),
            Pane::ManagedProfiles {
                revision,
                header: header.as_bytes(),
                frame: frame.as_bytes()
            }
        ));
        assert_eq!(profiles, node(&ui, "Profiles"));
        let picker = node(&ui, "Browsing profile");
        if let Some(stale) = last_picker.replace(picker) {
            assert!(!menus::pick(&mut ui, stale, 1));
        }
        let folder = node(&ui, "Choose download location");
        if let Some(stale) = old_folder {
            assert!(!click(&mut ui, stale));
        }
        old_folder = Some(folder);
        let ask = node(&ui, "Ask where to save each download");
        let engine = node(&ui, "Search engine");
        assert_eq!(
            ui.inspect()
                .iter()
                .any(|n| n.text == "Command bar search providers"),
            revision >= 7
        );
        if let Some(stale) = old_engine.replace(engine) {
            assert!(!menus::pick(&mut ui, stale, 0));
        }
        match revision {
            1 => assert!(click(&mut ui, folder)),
            2 => {
                // SAFETY: synthetic switch dispatch on the owning thread.
                assert_eq!(
                    unsafe { eidos_ui_event(&mut ui, ask, 2, Bytes::default(), 1) },
                    1
                );
            }
            3 => {
                let privacy = node(&ui, "Privacy and Security");
                assert!(click(&mut ui, privacy));
            }
            4 => assert!(menus::pick(&mut ui, engine, 1)),
            5 => {
                let suggestions = node(&ui, "Include search engine suggestions");
                // SAFETY: synchronous event on a synthetic switch in the live root.
                assert_eq!(
                    unsafe { eidos_ui_event(&mut ui, suggestions, 2, Bytes::default(), 1) },
                    1
                );
            }
            6 => {
                let manage = node(&ui, "Manage search engines");
                assert!(click(&mut ui, manage));
            }
            7 => {
                let catalog = node(&ui, "Remove Catalog");
                let remove = node(&ui, "Remove Index");
                assert_ne!(catalog, remove);
                assert!(ui
                    .inspect()
                    .iter()
                    .any(|n| n.text == "https://index.invalid/{query}"));
                old_remove = Some(remove);
                assert!(click(&mut ui, remove));
                let session = line();
                let frame = line();
                assert!(!frame.contains("index.invalid"));
                let prompt = aven_settings_view::confirmation::ProviderRemoval::mount(
                    &mut ui,
                    &session,
                    frame.as_bytes(),
                    emit,
                )
                .unwrap();
                assert!(ui.inspect().iter().any(|n| n.text == "Remove “Index”?"));
                accept_confirmation(&mut ui, prompt, "Remove Provider");
            }
            8 => {
                let name = node(&ui, "Provider name");
                let address = node(&ui, "Provider query URL");
                let add = node(&ui, "Add Provider");
                assert!(!click(&mut ui, add));
                edit(&mut ui, name, "Catalog");
                assert!(ui
                    .inspect()
                    .iter()
                    .any(|n| n.text == "A provider with this name already exists."));
                edit(&mut ui, address, "https://atlas.invalid/?q=%s");
                assert!(!click(&mut ui, add));
                edit(&mut ui, name, "Atlas");
                edit(&mut ui, address, "invalid");
                assert!(!click(&mut ui, add));
                edit(&mut ui, address, "https://atlas.invalid/?q=%s");
                assert_eq!(name, node(&ui, "Provider name"));
                assert_eq!(address, node(&ui, "Provider query URL"));
                old_add = Some(add);
                emit(b"refresh provider");
            }
            9 => {
                assert!(!click(&mut ui, old_add.unwrap()));
                let fields = ui.inspect();
                for (label, value) in [
                    ("Provider name", "Atlas"),
                    ("Provider query URL", "https://atlas.invalid/?q=%s"),
                ] {
                    assert!(fields.iter().any(|n| n.label == label && n.text == value));
                }
                let add = node(&ui, "Add Provider");
                assert!(click(&mut ui, add));
                old_add = Some(add);
            }
            10 => {
                assert!(!click(&mut ui, old_add.unwrap()));
                let add = node(&ui, "Add Provider");
                assert!(!click(&mut ui, add));
                for label in ["Provider name", "Provider query URL"] {
                    assert!(ui
                        .inspect()
                        .iter()
                        .any(|n| n.label == label && n.text.is_empty()));
                }
                assert!(!ui.inspect().iter().any(|n| n.label == "Remove Atlas"));
                assert!(!click(&mut ui, old_remove.unwrap()));
                assert!(menus::pick(&mut ui, picker, 1));
            }
            11 => {
                assert!(ui.inspect().iter().any(|n| n.text == "Other location"));
                assert!(!ui.inspect().iter().any(|n| n.label == "Remove Index"));
                assert!(menus::pick(&mut ui, picker, 0));
            }
            12..=14 => {
                assert!(!ui.inspect().iter().any(|n| n.text == "Other location"));
                node(&ui, "Remove Index");
                let menu = profile_menu::open(&mut ui);
                let action = if revision == 12 {
                    3
                } else {
                    revision as u32 - 12
                };
                profile_menu::invoke(&mut ui, &menu, action);
                if action == 3 {
                    let prompt = aven_settings_view::confirmation::ProfileRemoval::mount(
                        &mut ui,
                        &line(),
                        line().as_bytes(),
                        emit,
                    )
                    .unwrap();
                    accept_confirmation(&mut ui, prompt, "Remove Profile");
                } else {
                    name_editor(
                        windows,
                        if action == 1 {
                            NameForm::Profile
                        } else {
                            NameForm::EditProfile
                        },
                    );
                    if revision == 14 {
                        name_editor(windows, NameForm::ProfileIcons);
                        name_editor(windows, NameForm::ProfileEmoji);
                        name_editor(windows, NameForm::Space);
                        name_editor(windows, NameForm::SpaceIcons);
                        space_profile(windows);
                    }
                }
            }
            _ => {
                let remove = node(&ui, "Remove Index");
                let section = node(&ui, "Passwords & Autofill");
                assert!(click(&mut ui, section));
                let nav = line();
                let controls = line();
                assert!(view.present(
                    next_delivery(),
                    nav.as_bytes(),
                    Pane::Autofill {
                        revision: 1,
                        frame: controls.as_bytes()
                    }
                ));
                assert!(!click(&mut ui, remove));
                assert!(!menus::pick(&mut ui, picker, 1));
                assert!(!menus::pick(&mut ui, engine, 0));
                assert!(!click(&mut ui, folder));
                assert!(!ui
                    .inspect()
                    .iter()
                    .any(|n| n.text == "Downloads" || n.label == "Choose download location"));
            }
        }
    }
    let title = "Show built-in password suggestions";
    let toggle = node(&ui, title);
    let managed = node(&ui, "Fill addresses and contact details");
    // SAFETY: the synthetic UI owns these switches for the synchronous dispatch.
    unsafe {
        eidos_ui_event(&mut ui, managed, 2, Bytes::default(), 1);
        assert_eq!(eidos_ui_event(&mut ui, toggle, 2, Bytes::default(), 0), 1);
    }
    let nav = line();
    let controls = line();
    assert!(view.present(
        next_delivery(),
        nav.as_bytes(),
        Pane::Autofill {
            revision: 2,
            frame: controls.as_bytes()
        }
    ));
    assert_ne!(toggle, node(&ui, title));
    // SAFETY: a stale ID cannot dispatch on this still-live UI.
    assert_eq!(
        unsafe { eidos_ui_event(&mut ui, toggle, 2, Bytes::default(), 1) },
        0
    );
    let managers = if windows {
        [
            "Manage Saved Passwords",
            "Manage Addresses",
            "Manage Payment Methods",
        ]
    } else {
        [
            "Open Password Manager…",
            "More Addresses…",
            "More Payment Methods…",
        ]
    };
    for (offset, name) in managers.into_iter().enumerate() {
        let button = node(&ui, name);
        assert!(click(&mut ui, button));
        let nav = line();
        let controls = line();
        let revision = offset as u64 + 3;
        assert!(view.present(
            next_delivery(),
            nav.as_bytes(),
            Pane::Autofill {
                revision,
                frame: controls.as_bytes()
            }
        ));
        assert!(!click(&mut ui, button));
    }
    let back = node(&ui, "General");
    assert!(click(&mut ui, back));
    general(&mut view, 3, next_delivery());
    assert!(!ui.inspect().iter().any(|n| n.label == title));
    emit(b"profiles verified");
    let section = node(&ui, "Shortcuts");
    assert!(click(&mut ui, section));
    let record = if windows {
        "Shortcut: New Tab…, Ctrl+T"
    } else {
        "Shortcut: ⌘T"
    };
    let all = if windows {
        "Reset all shortcuts"
    } else {
        "Reset All Shortcuts…"
    };
    let mut retired = None;
    for revision in 1..=5 {
        let nav = line();
        let frame = line();
        assert!(view.present(
            next_delivery(),
            nav.as_bytes(),
            Pane::Shortcuts {
                revision,
                frame: frame.as_bytes()
            }
        ));
        if let Some(id) = retired {
            assert!(!click(&mut ui, id));
        }
        assert_eq!(section, node(&ui, "Shortcuts"));
        let target = match revision {
            1 => record,
            2 => "Disable New Tab…",
            3 => "Reset New Tab…",
            4 => all,
            _ => {
                assert!(!ui.inspect().iter().any(|n| n.text == "New Tab…"));
                "General"
            }
        };
        let button = node(&ui, target);
        assert!(click(&mut ui, button));
        if revision == 4 {
            let session = line();
            let frame = line();
            let prompt = aven_settings_view::confirmation::ShortcutReset::mount(
                &mut ui,
                &session,
                frame.as_bytes(),
                emit,
            )
            .unwrap();
            assert!(shows(&ui, "Reset all shortcuts?"));
            assert!(shows(
                &ui,
                "Your custom keyboard bindings will be replaced with Aven’s defaults."
            ));
            accept_confirmation(&mut ui, prompt, "Reset Shortcuts");
        }
        retired = Some(button);
    }
    general(&mut view, 4, next_delivery());
    assert!(!ui.inspect().iter().any(|n| n.label == all));
    emit(b"shortcuts verified");
    let privacy = node(&ui, "Privacy");
    assert!(click(&mut ui, privacy));
    let mut stale = None;
    let diagnostics = if windows {
        "Keep diagnostics on this PC"
    } else {
        "Share diagnostics with Aven"
    };
    for revision in 1..=11 {
        let nav = line();
        let frame = line();
        assert!(view.present(
            next_delivery(),
            nav.as_bytes(),
            Pane::Protection {
                revision,
                frame: frame.as_bytes()
            }
        ));
        assert!(ui.inspect().iter().any(|n| n.text == "Aven Armour"));
        let ads = node(&ui, "Block ads");
        let trackers = node(&ui, "Block trackers");
        assert_eq!(privacy, node(&ui, "Privacy"));
        // SAFETY: the live root dispatches switch events synchronously with no text.
        unsafe {
            if let Some((old, button)) = stale {
                if button {
                    assert!(!click(&mut ui, old));
                } else {
                    assert_eq!(eidos_ui_event(&mut ui, old, 2, Bytes::default(), 1), 0);
                }
            }
            if (3..=6).contains(&revision) {
                assert!(shows(&ui, "Site exceptions"));
                assert!(shows(&ui, "sub.example.test"));
                assert_eq!(shows(&ui, "example.test"), revision != 6);
                let (label, value) = match revision {
                    3 => ("Allow trackers on example.test", Some(true)),
                    4 => ("Allow ads on example.test", Some(false)),
                    5 => ("Remove exception for example.test", None),
                    _ => ("Allow trackers on sub.example.test", Some(false)),
                };
                let id = node(&ui, label);
                if let Some(value) = value {
                    assert!(startup::toggle(&mut ui, id, value));
                } else {
                    assert!(click(&mut ui, id));
                }
                stale = Some((id, value.is_none()));
                continue;
            }
            if revision == 7 || revision == 8 {
                let field = node(&ui, "Site address for Aven Armour exception");
                let add = node(&ui, "Add site exception");
                assert!(!click(&mut ui, add));
                assert!(!shows(&ui, "Enter a valid website address."));
                if revision == 7 {
                    edit(&mut ui, field, "a b");
                    assert!(click(&mut ui, add));
                    assert!(shows(&ui, "Enter a valid website address."));
                    assert_eq!(node(&ui, "Site address for Aven Armour exception"), field);
                    edit(&mut ui, field, "https://[fe80::1%25en_0]/path");
                    composition(&mut ui, field, true);
                    assert!(!click(&mut ui, add));
                    eidos_ui_event(&mut ui, field, 3, Bytes::default(), 0);
                    composition(&mut ui, field, false);
                    assert!(click(&mut ui, add));
                } else {
                    assert!(shows(&ui, "[fe80::1%25en_0]"));
                    edit(&mut ui, field, "[fe80::1%25en_0]");
                    assert_eq!(eidos_ui_event(&mut ui, field, 3, Bytes::default(), 0), 1);
                }
                stale = Some((add, true));
                continue;
            }
            assert!(!shows(&ui, "Site exceptions"));
            if revision >= 9 {
                for id in [ads, trackers] {
                    eidos_ui_event(&mut ui, id, 2, Bytes::default(), 1);
                }
            }
            match revision {
                1..=2 => {
                    let target = if revision == 1 { ads } else { trackers };
                    assert_eq!(eidos_ui_event(&mut ui, target, 2, Bytes::default(), 0), 1);
                    stale = Some((target, false));
                }
                9 => {
                    let toggle = node(&ui, diagnostics);
                    assert_eq!(eidos_ui_event(&mut ui, toggle, 2, Bytes::default(), 1), 1);
                    stale = Some((toggle, false));
                }
                10 => {
                    let toggle = node(&ui, diagnostics);
                    eidos_ui_event(&mut ui, toggle, 2, Bytes::default(), 0);
                    assert!(ui.inspect().iter().any(|n| n.text == "Try again"));
                    let retry = node(&ui, "Retry Turning Off");
                    assert!(click(&mut ui, retry));
                    stale = Some((toggle, false));
                }
                _ => assert!(!ui
                    .inspect()
                    .iter()
                    .any(|n| n.label == diagnostics || n.label == "Retry Turning Off")),
            }
        }
    }
    let back = node(&ui, "General");
    assert!(click(&mut ui, back));
    general(&mut view, 5, next_delivery());
    assert!(!ui.inspect().iter().any(|n| n.label == "Block ads"));
    emit(b"protection verified");
    let section = node(&ui, if windows { "App Icon" } else { "Dock Icon" });
    assert!(click(&mut ui, section));
    view.clear(next_delivery());
    assert!(!click(&mut ui, links));
    icon_presets(window, windows);
}

fn icon_presets(window: &Id, windows: bool) {
    use aven_settings_view::icon_presets::IconPresets;
    let mut ui = Ui::new("Icons", "space.aven.component", 560., 520.);
    let mut pane = IconPresets::mount(&mut ui, window.as_str(), &line(), emit).unwrap();
    ui.on_snapshot(|_| Ok(()));
    let button = |ui: &Ui, title: &str| {
        ui.inspect()
            .iter()
            .find(|n| n.kind == 15 && n.label == title)
            .unwrap()
            .id
    };
    let mut revision = 0;
    let mut refresh = |pane: &mut IconPresets| {
        revision += 1;
        assert!(pane.apply(revision, Some(line().as_bytes())));
    };
    let current = "Current icon · Ivory";
    let cobalt = "Current icon · Ivory   ·   Preview Cobalt";
    let actions = if windows {
        vec![
            ("Cobalt", current),
            ("Reset to default", cobalt),
            ("Midnight", current),
            ("Apply icon", "Current icon · Ivory   ·   Preview Midnight"),
            ("Cobalt", current),
        ]
    } else {
        vec![("Cobalt", "")]
    };
    let mut stale = None;
    for (title, summary) in actions {
        refresh(&mut pane);
        if let Some(id) = stale {
            assert!(!click(&mut ui, id));
        }
        if windows {
            assert!(shows(&ui, summary));
            assert!(shows(&ui, "Preview unavailable"));
        } else {
            assert!(!ui.inspect().iter().any(|n| n.label == "Apply icon"));
        }
        let id = button(&ui, title);
        assert!(click(&mut ui, id));
        stale = Some(id);
    }
    refresh(&mut pane);
    if windows {
        assert!(shows(&ui, cobalt));
    }
    let retired = button(&ui, "Midnight");
    pane.clear();
    assert!(!click(&mut ui, retired));
    emit(b"dismiss icons");
    refresh(&mut pane);
    assert!(!click(&mut ui, retired));
    if windows {
        assert!(shows(&ui, current));
        button(&ui, "Ivory, selected");
    } else {
        button(&ui, "Ivory");
    }
    pane.clear();
    emit(b"icons verified");
}

fn mac() {
    let window = line();
    let session = line();
    let mut view = TransientSearch::open(&window, &session, emit).unwrap();
    assert!(view.apply(1, Some(line().as_bytes())));
    assert!(view.suggestions().is_none());
    assert!(!view.back_available());
    let initial = view.stamp().unwrap();
    assert!(view.apply(2, Some(line().as_bytes())));
    let empty = view.suggestions().unwrap();
    assert_eq!(empty.empty_message(), Some("No matching settings"));
    assert!(!view.choose(&empty, Choice::Enter));
    assert!(view.apply(3, Some(line().as_bytes())));
    let choices = view.suggestions().unwrap();
    assert_eq!(choices.rows()[0], "Privacy");
    assert_eq!(choices.rows()[1], "Space VPN  ·  Privacy");
    assert!(view.choose(&choices, Choice::Pick(1)));
    assert!(!view.choose(&choices, Choice::Enter));

    let next = line();
    assert_ne!(next, session);
    let mut reopened = TransientSearch::open(&window, &next, emit).unwrap();
    assert!(reopened.apply(1, Some(line().as_bytes())));
    assert!(reopened.back_available());
    assert!(!reopened.back(&initial));
    assert!(!reopened.choose(&choices, Choice::Enter));
    let active = reopened.stamp().unwrap();
    assert!(reopened.back(&active));
    assert!(!reopened.back(&active));

    let mut general = TransientSearch::open(&window, &line(), emit).unwrap();
    assert!(general.apply(1, Some(line().as_bytes())));
    assert!(general.suggestions().is_none());
    assert!(general.apply(2, Some(line().as_bytes())));
    let group = general.suggestions().unwrap();
    assert_eq!(group.rows(), ["Tab switcher  ·  General"]);
    assert!(general.choose(&group, Choice::Enter));
    assert!(!general.choose(&group, Choice::Pick(0)));
    general_pane(&window, false);
}

fn windows() {
    let mut ui = Ui::new("Settings", "space.aven.component", 320., 48.);
    let window = line();
    let mut view =
        WindowsHeader::mount(&mut ui, &window, &line(), |name| name == "arrow.left", emit).unwrap();
    ui.on_snapshot(|_| Ok(()));
    assert!(view.apply(1, Some(line().as_bytes())));
    assert!(view.suggestions().is_none());
    assert!(view.apply(2, Some(line().as_bytes())));
    let empty = view.suggestions().unwrap();
    assert_eq!(empty.empty_message(), Some("No matching settings"));
    assert!(!view.choose(&empty, Choice::Enter));
    assert!(view.apply(3, Some(line().as_bytes())));
    let choices = view.suggestions().unwrap();
    assert_eq!(choices.rows()[0], "Privacy");
    assert!(view.choose(&choices, Choice::Enter));
    assert!(view.apply(4, Some(line().as_bytes())));
    assert!(!view.choose(&choices, Choice::Pick(0)));
    let back = ui
        .inspect()
        .into_iter()
        .find(|n| n.label == "Back")
        .unwrap()
        .id;
    assert!(click(&mut ui, back));

    assert!(view.apply(5, Some(line().as_bytes())));
    let unavailable = view.suggestions().unwrap();
    assert_eq!(unavailable.empty_message(), Some("No matching settings"));
    assert!(!view.choose(&unavailable, Choice::Enter));
    assert!(view.apply(6, Some(line().as_bytes())));
    let group = view.suggestions().unwrap();
    assert_eq!(group.rows(), ["Tab switcher  ·  General"]);
    assert!(view.choose(&group, Choice::Pick(0)));
    assert!(!view.choose(&group, Choice::Enter));
    assert!(view.apply(7, Some(line().as_bytes())));
    assert!(view.suggestions().is_none());
    general_pane(&window, true);
}

fn quick_view(windows: bool) {
    use aven_settings_view::quick_view::QuickView;
    let labels = ["Close Quick View", "Maximize Quick View", "Open in Split"];
    let count = if windows { 2 } else { 3 };
    for target in &labels[..count] {
        let mut ui = Ui::new("Quick View", "space.aven.component", 36., 100.);
        let mut rail = QuickView::mount(&mut ui, &line(), emit).unwrap();
        ui.on_snapshot(|_| Ok(()));
        let frame = line();
        assert!(!frame.contains("quick.invalid") && !frame.contains("synthetic"));
        assert!(rail.apply(1, Some(frame.as_bytes())));
        let buttons: Vec<_> = ui.inspect().into_iter().filter(|n| n.kind == 15).collect();
        assert_eq!(
            buttons.iter().map(|n| n.label.as_str()).collect::<Vec<_>>(),
            &labels[..count]
        );
        let id = buttons.iter().find(|n| n.label == *target).unwrap().id;
        assert!(click(&mut ui, id));
        assert!(buttons.iter().all(|n| !click(&mut ui, n.id)));
    }
}

fn tab_icon(windows: bool) {
    use aven_settings_view::profile_editor::ProfileEditor;
    let paths: &[&[&str]] = if windows {
        &[&["Home", "Use Website Icon"], &["Emoji"]]
    } else {
        &[&["💻"], &["Use Website Icon"], &["Emoji"]]
    };
    for actions in paths {
        let mut ui = Ui::new("Change Icon", "space.aven.component", 370., 450.);
        let mut editor = ProfileEditor::mount_tab_icon(
            &mut ui,
            &line(),
            |raw| {
                emit(&serde_json::to_vec(raw).unwrap());
                serde_json::from_str(&line()).unwrap()
            },
            |revision, preset, emoji| {
                let draft = serde_json::json!({"revision":revision,"name":"","preset":preset,"emoji":emoji});
                emit(draft.to_string().as_bytes());
                serde_json::from_str(&line()).unwrap()
            },
            emit,
        ).unwrap();
        ui.on_snapshot(|_| Ok(()));
        for (index, &target) in actions.iter().enumerate() {
            let frame = line();
            assert!(!frame.contains("quick.invalid") && !frame.contains("synthetic"));
            if index > 0 {
                let state = serde_json::from_str::<serde_json::Value>(&frame).unwrap();
                assert_eq!(state["icons"]["selected"], 1);
                assert_eq!(state["failed"], true);
            }
            assert!(editor.apply(index as u64 + 1, Some(frame.as_bytes())));
            let control = |ui: &Ui, label: &str| {
                ui.inspect()
                    .into_iter()
                    .find(|n| n.label == label || n.kind == 3 && n.text == label)
                    .unwrap()
                    .id
            };
            let id = control(&ui, target);
            if target == "Emoji" {
                let save = control(&ui, "Save");
                if windows {
                    edit(&mut ui, id, "ab");
                    assert!(click(&mut ui, save));
                    assert!(ui.inspect().iter().any(|node| node.text
                        == "Choose an icon, enter one emoji or use the website icon."));
                }
                edit(&mut ui, id, "👩🏽‍🚀");
                composition(&mut ui, id, true);
                assert!(!click(&mut ui, save));
                composition(&mut ui, id, false);
            } else {
                assert!(click(&mut ui, id));
            }
            if windows || target != "Use Website Icon" {
                let save = control(&ui, "Save");
                assert!(click(&mut ui, save));
                assert!(!click(&mut ui, save));
            }
        }
    }
}

#[path = "../tests/support/startup.rs"]
pub mod startup;

#[path = "../tests/support/setup_search.rs"]
mod setup_search;

fn setup_engine(windows: bool) {
    let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 460., 400.);
    let mut setup =
        aven_settings_view::setup::SetupSearch::mount(&mut ui, &line(), &line(), emit).unwrap();
    ui.on_snapshot(|_| Ok(()));
    assert!(setup.apply(1, Some(line().as_bytes())));
    let bing = setup_search::verify(&mut ui, windows, 0);
    assert!(click(&mut ui, bing));
    assert!(setup.apply(2, Some(line().as_bytes())));
    setup_search::verify(&mut ui, windows, 2);
    emit(b"applied");
}

fn setup_default(windows: bool) {
    use aven_settings_view::default_browser::SetupDefaultBrowser;
    let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 460., 400.);
    let mut setup = SetupDefaultBrowser::mount(&mut ui, &line(), &line(), emit).unwrap();
    ui.on_snapshot(|_| Ok(()));
    assert!(setup.apply(1, Some(line().as_bytes())));
    assert!(shows(
        &ui,
        if windows {
            "Choose Aven for HTTP and HTTPS links in Windows Settings."
        } else {
            "macOS will ask you to confirm."
        }
    ));
    let request = |ui: &mut Ui| {
        let button = ui
            .inspect()
            .into_iter()
            .find(|n| n.label == "Make Aven Default…")
            .unwrap()
            .id;
        assert!(click(ui, button));
    };
    request(&mut ui);
    if windows {
        assert!(setup.apply(2, Some(line().as_bytes())));
        assert!(shows(&ui, "Could not open Windows default apps settings."));
        request(&mut ui);
    }
    assert!(setup.apply(if windows { 3 } else { 2 }, Some(line().as_bytes())));
    assert!(shows(
        &ui,
        if windows {
            "Aven is your default browser for HTTP and HTTPS links."
        } else {
            "Aven is your default"
        }
    ));
    assert!(ui.inspect().iter().all(|n| n.label != "Make Aven Default…"));
    emit(b"applied");
}

fn setup_blocking(windows: bool) {
    let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 460., 400.);
    let mut setup = aven_settings_view::setup::SetupBlocking::mount(
        &mut ui,
        &line(),
        &line(),
        eidos::signal(460.),
        emit,
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    for (index, state) in [[true, true], [false, true], [false, false]]
        .into_iter()
        .enumerate()
    {
        assert!(setup.apply(index as u64 + 1, Some(line().as_bytes())));
        let nodes = ui.inspect();
        assert_eq!(nodes.iter().filter(|n| n.text == "\u{F1F4}").count(), 1);
        assert_eq!(nodes.iter().any(|n| n.text == "A quieter page."), !windows);
        let controls = startup::named_switches(
            &mut ui,
            "Aven Armour",
            ["Block ads", "Block trackers"],
            state,
            [true, true],
        );
        if index < 2 {
            assert!(startup::toggle(&mut ui, controls[index], false));
        }
    }
    emit(b"applied");
}

#[path = "../tests/support/owned.rs"]
mod owned;

fn setup_navigation() {
    for label in [
        "Continue",
        "Not Now",
        "Continue",
        "Back",
        "Skip Setup",
        "Save and Continue",
    ] {
        owned::with_app(
            || {
                let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 460., 400.);
                let setup = aven_settings_view::setup::SetupNavigation::mount(
                    &mut ui,
                    &line(),
                    &line(),
                    eidos::signal(460.),
                    emit,
                )
                .unwrap();
                ui.on_snapshot(|_| Ok(()));
                (ui, setup)
            },
            |ui, mut setup| {
                assert!(setup.apply(1, Some(line().as_bytes())));
                let id = ui
                    .inspect()
                    .into_iter()
                    .find(|node| node.label == label)
                    .unwrap()
                    .id;
                assert!(click(ui, id));
                // A disabled control may still acknowledge a native message.
                // The owner expects a single proposal before this marker.
                let _ = click(ui, id);
                emit(b"applied");
            },
        );
    }
}

fn setup_search_page(windows: bool) {
    use aven_settings_view::setup::{Page, SetupPage};
    owned::with_app(
        || {
            let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 460., 400.);
            let page = SetupPage::mount(
                &mut ui,
                &line(),
                &line(),
                &line(),
                Page::Search,
                eidos::signal(408.),
                eidos::signal(460.),
                emit,
            )
            .unwrap();
            ui.on_snapshot(|_| Ok(()));
            (ui, page)
        },
        |ui, mut page| {
            for (index, selected) in [0, 2].into_iter().enumerate() {
                assert!(page.apply(
                    index as u64 + 1,
                    Some(line().as_bytes()),
                    Some(line().as_bytes())
                ));
                let bing = setup_search::verify(ui, windows, selected);
                let nodes = ui.inspect();
                let save = nodes
                    .iter()
                    .find(|n| n.label == "Save and Continue")
                    .unwrap()
                    .id;
                let google = nodes
                    .iter()
                    .find(|n| n.kind == 20 && n.text.starts_with("Google "))
                    .unwrap()
                    .id;
                let (first, queued) = if index == 0 {
                    (bing, save)
                } else {
                    (save, google)
                };
                assert!(click(ui, first));
                let _ = click(ui, queued);
                emit(b"applied");
            }
            assert!(!page.apply(3, None, None));
            assert!(!ui.inspect().iter().any(|n| matches!(n.kind, 15 | 20)));
        },
    );
}

fn setup_ready(windows: bool) {
    owned::with_app(
        || {
            let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 640., 520.);
            let ready = aven_settings_view::setup::SetupReady::mount(
                &mut ui,
                &line(),
                &line(),
                eidos::signal(640.),
                emit,
            )
            .unwrap();
            ui.on_snapshot(|_| Ok(()));
            (ui, ready)
        },
        |ui, mut ready| {
            let tour = if windows {
                "Take a Tour"
            } else {
                "Explore Aven"
            };
            for (index, title) in [tour, "Start Browsing"].into_iter().enumerate() {
                assert!(ready.apply(index as u64 + 1, Some(line().as_bytes())));
                let controls = ui.inspect();
                assert_eq!(controls.iter().any(|node| node.label == "Back"), !windows);
                let action = controls.iter().find(|node| node.label == title).unwrap();
                assert!(click(ui, action.id));
                let _ = click(ui, action.id);
                emit(b"applied");
            }
        },
    );
}

fn setup_tour(windows: bool, replay: bool) {
    owned::with_app(
        || {
            let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 640., 520.);
            let tour = aven_settings_view::setup::SetupTour::mount(
                &mut ui,
                &line(),
                &line(),
                eidos::signal(640.),
                emit,
            )
            .unwrap();
            ui.on_snapshot(|_| Ok(()));
            (ui, tour)
        },
        |ui, mut tour| {
            for (index, title) in [
                "Spaces and profiles",
                "Essentials and pins",
                "Command bar",
                "Split view",
                "Glance",
            ]
            .into_iter()
            .enumerate()
            {
                assert!(tour.apply(index as u64 + 1, Some(line().as_bytes())));
                let controls = ui.inspect();
                // Text nodes carry the caption in text. The Windows Glance
                // example repeats the title in its decorative result.
                assert_eq!(
                    controls.iter().filter(|node| node.text == title).count(),
                    if windows && title == "Glance" { 2 } else { 1 }
                );
                assert_eq!(
                    controls.iter().any(|node| node.label == "Back"),
                    !replay || index != 0
                );
                let primary = match (windows && index == 4, replay) {
                    (true, true) => "Done",
                    (true, false) => "Start Browsing",
                    _ => "Continue",
                };
                let action = controls.iter().find(|node| node.label == primary).unwrap();
                assert!(click(ui, action.id));
                let _ = click(ui, action.id);
                emit(b"applied");
            }
        },
    );
}

fn main() {
    mac();
    windows();
    quick_view(false);
    tab_icon(false);
    quick_view(true);
    tab_icon(true);
    setup_blocking(false);
    setup_blocking(true);
    setup_default(false);
    setup_default(true);
    setup_engine(false);
    setup_engine(true);
    setup_navigation();
    setup_navigation();
    setup_search_page(false);
    setup_search_page(true);
    setup_ready(false);
    setup_ready(true);
    setup_tour(false, false);
    setup_tour(true, false);
    setup_tour(true, true);
}
