//! The tab dialog shares the editor's tickets, field and composition ownership.
//! Only WinUI uses the named preset catalog and staged reset for this target.
use super::*;
use eidos::{Align, Color, ColorScheme, GridTrack};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct TabIcon {
    version: u8,
    session: Id,
    revision: u64,
    style: Style,
    failed: bool,
    icons: Object<Icons>,
}

pub(super) fn decode(bytes: &[u8]) -> Option<Frame> {
    let Object(page): Object<TabIcon> = serde_json::from_slice(bytes).ok()?;
    Some(Frame {
        version: page.version,
        session: page.session,
        revision: page.revision,
        style: page.style,
        failed: page.failed,
        icons: Some(page.icons.0),
        mode: Mode::Edit,
        name: String::new(),
        profiles: None,
    })
}

pub(super) fn valid(page: &Frame, owner: &Owner, prior: u64) -> bool {
    let Some(icons) = page.icons.as_ref() else {
        return false;
    };
    let Some(text) = &icons.emoji else {
        return false;
    };
    if text.len() > 16384
        || text.contains(char::is_control)
        || (!text.is_empty() && icons.selected != -1)
        || Some(page.revision) != prior.checked_add(1)
        || page.failed != (prior != 0)
    {
        return false;
    }
    match page.style {
        Style::Mac => {
            // Preserve existing named icons verbatim. Only committed keyboard
            // edits are reduced to one Swift Character.
            !page.failed
                && icons.selected == -1
                && (text.is_empty()
                    || PRESETS.iter().any(|(key, _, _)| *key == text.as_str())
                    || owner
                        .normalize
                        .as_ref()
                        .is_some_and(|normalize| normalize(text) == *text))
        }
        Style::Windows => {
            (RESET_PROFILE..PRESETS.len() as i32).contains(&icons.selected)
                && if page.failed {
                    owner.retry.borrow().as_ref() == Some(icons)
                } else {
                    icons.selected != RESET_PROFILE
                }
        }
    }
}

const OPTIONS: [&str; 18] = [
    "📁", "💻", "🛠️", "📚", "🌿", "🏠", "💼", "🎨", "🎮", "🎵", "⭐️", "🔖", "🧪", "💬", "📰", "✈️",
    "🍿", "🛒",
];

pub(super) fn mac_grid(ui: &mut Ui, form: &Rc<Form>, field: impl FnOnce(&mut Ui)) {
    let scheme = ui.color_scheme();
    ui.grid(style! {gap:8,grid_columns:vec![GridTrack::fraction(1.);6]}, |ui| {
        for icon in OPTIONS {
            let pick = form.clone();
            let state = form.clone();
            let palette = scheme.clone();
            ui.button_content(icon, move || {
                batch(|| pick.sync(Change::Emoji(icon)));
            }, |ui| {
                ui.decorative_text(move || icon.into()).style(|| style! {font_size:24});
            }).style(move || {
                let selected = state.committed.with(|d| d.fields[1] == icon);
                let dark = palette.get() == Some(ColorScheme::Dark);
                let color = if dark {0xffffff00} else {0};
                let alpha = if selected {0x29} else {0x0a};
                style! {height:40,width:40,radius:8,align:Align::Center,justify:Justify::Center,
                    button_variant:ButtonVariant::Plain,background:Color(color | alpha),enabled:state.active()}
            });
        }
    });
    preset_grid::emoji_row(ui, field);
    let website = form.clone();
    let live = form.clone();
    ui.button("Use Website Icon", move || {
        website.owner.send(website.revision, "website")
    })
    .style(move || style! {enabled:live.active()});
}
