//! FolderTree and the host own hierarchy, destination order and edit authority.
use super::{
    valid_choices, Binding, Grant, Id, MenuItem, Object, Opening, Rc, Row, Snapshot, Token,
};
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    session: Id,
    revision: u64,
    window: Id,
    space: Id,
    presentation: Id,
    folder: Id,
    style: String,
    create: bool,
    top: bool,
    destinations: Vec<String>,
}

impl Binding {
    pub(super) fn folder(
        &self,
        snapshot: &Snapshot,
        presentation: &str,
        bytes: &[u8],
    ) -> Option<(usize, Opening)> {
        let Object(f): Object<Frame> = serde_json::from_slice(bytes).ok()?;
        let mac = match f.style.as_str() {
            "mac" => true,
            "windows" => false,
            _ => return None,
        };
        let scope = [&f.window, &f.space, &f.folder, &f.presentation];
        // The pinned SDK has no disabled submenu. The owner keeps
        // the native Mac menu when it cannot offer a destination.
        if f.version != 1
            || f.revision != 1
            || !self.current(snapshot, presentation, scope, &f.session)
            || (mac && !f.top && f.destinations.is_empty())
            || !valid_choices(f.destinations.iter().map(String::as_str), None, false)
        {
            return None;
        }
        let index = snapshot.rows.iter().position(|row| {
            matches!(row, Row::Folder { id, live: false, parent, .. }
                if id == &f.folder && parent.is_some() == f.top)
        })?;
        let token = Token(Rc::new(Grant {
            tab: None,
            mac,
            session: f.session,
            presentation: f.presentation,
            children: Vec::new(),
        }));
        let mut items = vec![
            token.action("rename", "Rename…", true),
            token.action("icon", "Change Icon…", true),
        ];
        let create = token.action("new", "New Subfolder", f.create);
        if mac {
            items.push(create);
        } else if f.create {
            items.insert(0, create);
        }
        let mut moves = Vec::new();
        if f.top {
            moves.push(token.action("top", "Top Level", true));
            if mac && !f.destinations.is_empty() {
                moves.push(MenuItem::Separator);
            }
        }
        for (index, label) in f.destinations.iter().enumerate() {
            moves.push(token.action(&format!("move|{index}"), label, true));
        }
        if !moves.is_empty() {
            items.push(MenuItem::Submenu {
                label: "Move Folder to".into(),
                items: moves,
            });
        }
        items.push(MenuItem::Separator);
        items.push(token.action("remove", "Remove Folder, Move Contents Up", true));
        Some((index, token.opening(items)?))
    }
}
