use super::*;
use aven_command_view::{EditorEvent, EditorInput, TabRequest};
use aven_desktop_view::{
    mount_window_with_command_editor, CommandOwner, CommandScope, CommandSource,
};
use std::{cell::RefCell, rc::Rc};

const LABEL: &str = "Command query";
type Record = (&'static str, u64, u64, u64, u64);

#[derive(Clone, Default)]
struct Owner(Rc<RefCell<Vec<Record>>>);

impl Owner {
    fn record(
        &self,
        source: CommandSource<'_>,
        kind: &'static str,
        revision: u64,
        generation: u64,
    ) {
        assert_eq!(source.scope.window, WINDOW);
        assert_eq!(source.scope.space, SPACE);
        assert_eq!(source.scope.session, OPEN);
        self.0.borrow_mut().push((
            kind,
            source.opening,
            source.root_revision,
            revision,
            generation,
        ));
    }
}

impl CommandOwner for Owner {
    fn seed(&self, scope: &CommandScope, opening: u64) -> Option<(String, String)> {
        assert_eq!(scope.session, if opening == 4 { OTHER } else { OPEN });
        self.0.borrow_mut().push(("seed", opening, opening, 0, 0));
        Some((LABEL.into(), "initial".into()))
    }
    fn event(&self, source: CommandSource<'_>, e: EditorEvent) {
        assert_eq!(&*e.session, OPEN);
        let kind = match e.input {
            EditorInput::Edit(text) => {
                assert_eq!(text, "local");
                "edit"
            }
            EditorInput::Submit(_) => "submit",
            EditorInput::Select(_) => "select",
        };
        self.record(source, kind, e.revision, e.generation);
    }
    fn tab(&self, source: CommandSource<'_>, e: TabRequest) -> bool {
        self.record(source, "tab", e.revision, e.generation);
        true
    }
}

fn setup(host: Host) -> (Ui, Owner) {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    let owner = Owner::default();
    mount_window_with_command_editor(&mut ui, WINDOW.into(), host, owner.clone()).unwrap();
    (ui, owner)
}

fn result(n: u64, opening: u64, generation: u64) -> Value {
    let mut frame = combined(n);
    let commands = &mut frame["content"]["commands"];
    commands["opening"] = json!(opening);
    commands["generation"] = json!(generation);
    frame
}

fn focus_count(ui: &mut Ui, id: u32) -> usize {
    let mut batch = Commands::default();
    let mut count = 0;
    // SAFETY: inspect scalar fields before further calls on this synthetic UI.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut batch), 1);
        for i in 0..batch.len {
            let cmd = &*batch.data.add(i);
            assert_ne!(cmd.op, 30);
            if cmd.op == 13 && cmd.id == id {
                count += 1;
            }
        }
    }
    count
}

#[test]
fn editor_retains_focus_target_and_routes_local_input() {
    for host in [Host::Mac, Host::Windows] {
        let (mut ui, owner) = setup(host);
        assert!(send(&mut ui, &result(1, 1, 0)));
        let id = node(&ui, LABEL).id;
        let find = node(&ui, "Find in page").id;
        let row = node(&ui, "New Document").id;
        assert_eq!(node(&ui, LABEL).text, "initial");
        assert_eq!(focus_count(&mut ui, id), 1);
        event(&mut ui, id, 1, "local");
        assert!(!send(&mut ui, &result(2, 1, 0)));
        event(&mut ui, row, 0, "");
        event(&mut ui, id, 3, "");
        assert!(send(&mut ui, &result(3, 1, 1)));
        assert_eq!(node(&ui, LABEL).id, id);
        assert_eq!(node(&ui, LABEL).text, "local");
        assert_eq!(node(&ui, "Find in page").id, find);
        assert_eq!(focus_count(&mut ui, id), 0);
        event(&mut ui, id, 3, "");
        event(&mut ui, id, 3, "");
        assert!(send(&mut ui, &result(4, 1, 1)));
        let mut handled = 0;
        // SAFETY: root and output live for this synchronous call.
        assert_eq!(
            unsafe { eidos::eidos_ui_plain_tab(&mut ui, id, &mut handled) },
            1
        );
        assert_eq!(handled, 1);
        assert!(send(&mut ui, &result(5, 1, 1)));
        let row = node(&ui, "New Document").id;
        event(&mut ui, row, 0, "");
        assert_eq!(focus_count(&mut ui, id), 0);
        assert_eq!(
            owner.0.take(),
            [
                ("seed", 1, 1, 0, 0),
                ("edit", 1, 1, 1, 1),
                ("submit", 1, 3, 3, 1),
                ("tab", 1, 4, 4, 1),
                ("select", 1, 5, 5, 1)
            ]
        );
    }
}

#[test]
fn dismissal_freezes_opening_and_regrant_rejects_old_results() {
    for host in [Host::Mac, Host::Windows] {
        let (mut ui, owner) = setup(host);
        assert!(send(&mut ui, &result(1, 1, 0)));
        let id = node(&ui, LABEL).id;
        let shield = ui.inspect().into_iter().find(|n| n.kind == 22).unwrap().id;
        event(&mut ui, id, 1, "local");
        event(&mut ui, shield, 0, "");
        event(&mut ui, shield, 0, "");
        let messages = drain(&mut ui);
        assert_eq!(messages.len(), 1);
        assert_eq!(messages[0]["kind"], "dismiss");
        assert_eq!(messages[0]["payload"], format!("2|{OPEN}|1|1|1"));
        assert!(!send(&mut ui, &result(2, 1, 1)));
        assert!(ui.inspect().iter().all(|n| n.label != LABEL));
        let mut closed = combined(3);
        closed["content"]["commands"] = Value::Null;
        assert!(send(&mut ui, &closed));
        let mut replacement = result(4, 4, 0);
        let commands = &mut replacement["content"]["commands"];
        commands["session"] = json!(OTHER);
        commands["state"]["session"] = json!(OTHER);
        assert!(send(&mut ui, &replacement));
        let back = back_button(&ui);
        let fresh = node(&ui, LABEL).id;
        assert_ne!(id, fresh);
        assert!(!send(&mut ui, &result(5, 1, 1)));
        assert_eq!(node(&ui, LABEL).id, fresh);
        assert_eq!(back_button(&ui), back);
        event(&mut ui, id, 1, "late");
        event(&mut ui, shield, 0, "");
        assert!(drain(&mut ui).is_empty());
        assert_eq!(
            owner.0.take(),
            [
                ("seed", 1, 1, 0, 0),
                ("edit", 1, 1, 1, 1),
                ("seed", 4, 4, 0, 0)
            ]
        );
    }
}

#[test]
fn generations_are_required_only_by_editor_hosts() {
    let (mut ui, owner) = setup(Host::Windows);
    assert!(!send(&mut ui, &combined(1)));
    assert!(owner.0.take().is_empty());
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    aven_desktop_view::mount_window_with_command_overlay(&mut ui, WINDOW.into(), Host::Mac)
        .unwrap();
    assert!(!send(&mut ui, &result(1, 1, 0)));
}

#[test]
fn frequent_strip_and_history_refresh_leave_page_and_editor_intact() {
    use super::overlays::{layout, Geometry};
    for host in [Host::Mac, Host::Windows] {
        let (mut ui, owner) = setup(host);
        let mut geometry = Geometry::new();
        let size = (1000., 720.);
        let mut initial = result(1, 1, 0);
        initial["content"]["commands"]["state"]["status"] = json!({"historyUnavailable":true});
        assert!(send(&mut ui, &initial));
        let field = node(&ui, LABEL).id;
        let row = node(&ui, "New Document").id;
        let tile = node(&ui, "東京, https://example.test/news, Frequent site").id;
        let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        let warning = ui
            .inspect()
            .into_iter()
            .find(|n| n.text == "Browsing history is temporarily unavailable.")
            .unwrap()
            .id;
        assert_eq!(focus_count(&mut ui, field), 1);
        layout(&mut ui, size, &mut geometry);
        let baseline = geometry[&page];
        let [input, site, first, message] = [field, tile, row, warning].map(|id| geometry[&id]);
        assert!(input.y + input.height <= site.y);
        assert!(site.y + site.height <= first.y);
        assert!(first.y + first.height <= message.y);
        assert!(message.y + message.height <= baseline.y + baseline.height);
        let mut refreshed = result(2, 1, 0);
        refreshed["content"]["commands"]["state"]["frequent"] = json!([]);
        assert!(send(&mut ui, &refreshed));
        assert_eq!(node(&ui, LABEL).id, field);
        assert_eq!(node(&ui, "New Document").id, row);
        assert_eq!(focus_count(&mut ui, field), 0);
        layout(&mut ui, size, &mut geometry);
        assert_eq!(geometry[&page], baseline);
        assert!(geometry[&row].y - geometry[&field].y < first.y - input.y);
        assert!(!ui.inspect().iter().any(|n| n.id == tile || n.id == warning));
        assert_eq!(event(&mut ui, tile, 0, ""), 0);
        assert_eq!(event(&mut ui, row, 0, ""), 1);
        assert_eq!(
            owner.0.take(),
            [("seed", 1, 1, 0, 0), ("select", 1, 2, 2, 0)]
        );
    }
}

#[test]
fn resizing_long_results_preserves_the_window_and_scope() {
    use super::overlays::{layout, Geometry};
    for host in [Host::Mac, Host::Windows] {
        let (mut ui, owner) = setup(host);
        let sizes = [(1120., 840.), (760., 400.), (1120., 840.)];
        let mut geometry = Geometry::new();
        let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        assert!(send(&mut ui, &page_frame(1, 7)));
        let back = back_button(&ui);
        let baseline = sizes.map(|size| {
            layout(&mut ui, size, &mut geometry);
            (geometry[&page], geometry[&back])
        });

        let mut opening = result(2, 2, 0);
        opening["content"]["find"]["state"]["replace_query"] = json!("seed");
        let rows = &mut opening["content"]["commands"]["state"]["list"];
        for i in 1..16 {
            let mut row = rows[0].clone();
            row["handle"] = json!(10 + i);
            row["title"] = json!(format!("Result {i}"));
            row["hint"] = json!("");
            row["selected"] = json!(false);
            rows.as_array_mut().unwrap().push(row);
        }
        assert!(send(&mut ui, &opening));
        let field = node(&ui, LABEL).id;
        let first = node(&ui, "New Document").id;
        let last = node(&ui, "Result 15").id;
        let mut viewport = first;
        let nodes = ui.inspect();
        loop {
            let ancestor = nodes.iter().find(|n| n.id == viewport).unwrap();
            if ancestor.kind == 6 {
                break;
            }
            viewport = ancestor.parent.expect("Missing results scroller");
        }
        assert_eq!(focus_count(&mut ui, field), 1);
        let mut heights = Vec::new();
        for (size, (bounds, toolbar)) in sizes.into_iter().zip(baseline) {
            layout(&mut ui, size, &mut geometry);
            assert_eq!(geometry[&page], bounds);
            assert_eq!(geometry[&back], toolbar);
            assert_eq!(node(&ui, LABEL).id, field);
            assert_eq!(node(&ui, "Result 15").id, last);
            let visible = geometry[&viewport];
            heights.push(visible.height);
            assert!(visible.height > 43. && visible.height <= 384.);
            assert!(visible.y >= geometry[&field].y + geometry[&field].height);
            assert!(visible.y + visible.height <= bounds.y + bounds.height);
            assert!(geometry[&last].y - geometry[&first].y > visible.height);
            assert_eq!(focus_count(&mut ui, field), 0);
        }
        assert!(heights[0] > heights[1]);
        assert_eq!(heights[0], heights[2]);
        assert_eq!(owner.0.take(), [("seed", 2, 2, 0, 0)]);
    }
}
