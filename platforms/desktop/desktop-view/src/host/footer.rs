//! A regular-window grant, scoped by the outer frame and sidebar presentation.
use super::{glyph, object, Heading, Id, Platform, RawValue, Space};
use aven_sidebar_view::footer::{Action, Footer, FooterView};
use eidos::{signal, style, Element, Signal, Ui};
use serde::Deserialize;
use std::rc::Rc;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Data<'a> {
    style: String,
    right: bool,
    width: u16,
    downloads_label: String,
    new_tab_only: bool,
    #[serde(borrow)]
    spaces: Vec<&'a RawValue>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Choice {
    id: Id,
    label: String,
    icon: String,
}

fn label(text: &str) -> bool {
    text.len() <= 4096
        && !text.trim().is_empty()
        && !text.contains(['\u{2028}', '\u{2029}'])
        && !text.contains(char::is_control)
}

pub(super) fn decode(raw: &RawValue, heading: &Heading) -> Option<(Footer, u16)> {
    let bytes = raw.get().as_bytes();
    if bytes.len() > 128 * 1024 {
        return None;
    }
    let data: Data = object(bytes)?;
    let (style, gap, outer_gaps) = match heading.platform {
        Platform::Mac => ("mac", 12, 24),
        Platform::Windows => ("windows", 8, 0),
    };
    // AvenView sidebar resize limits. Only accept the owner's complete fitting
    // strip: two outer insets, two fixed edge controls and the centered Spaces.
    // Mac SidebarFooter adds two HStack gaps, WinUI uses adjacent grid columns.
    // Eidos #63 has a desktop minimum of 32 for content buttons (including
    // selectable rows), even with FooterView's requested width of 28.
    const TARGET: usize = 32;
    let count = data.spaces.len();
    if data.style != style
        || data.new_tab_only
        || !label(&data.downloads_label)
        || !(256..=480).contains(&data.width)
        || !(1..=32).contains(&count)
        || 2 * (12 + TARGET) + outer_gaps + TARGET * count + gap * (count - 1)
            > usize::from(data.width)
    {
        return None;
    }
    let mut spaces = Vec::with_capacity(data.spaces.len());
    for value in data.spaces {
        let choice: Choice = object(value.get().as_bytes())?;
        if !label(&choice.label) || !glyph(&choice.icon) {
            return None;
        }
        spaces.push(Space {
            id: choice.id.as_str().into(),
            label: choice.label,
            icon: choice.icon,
        });
    }
    let selected = heading.space.id.as_str();
    if !spaces
        .iter()
        .any(|s| s.id == selected && s.icon == heading.space.icon)
    {
        return None;
    }
    Some((
        Footer {
            window: heading.window.clone(),
            presentation: heading.presentation.clone(),
            platform: heading.platform,
            right: data.right,
            spaces,
            selected: selected.into(),
            downloads_label: data.downloads_label,
            new_tab_only: false,
        },
        data.width,
    ))
}

// Reserve the page space available at the minimum desktop window width
// with the default sidebar (desktop/prototype/appearance.h).
fn fits(window: f32, width: u16) -> bool {
    window - f32::from(width) >= 560. - 320.
}

pub(crate) struct Slot {
    view: Rc<FooterView>,
    _resize: eidos::Effect,
    scope: Signal<Option<(String, u16)>>,
    viewport: eidos::Memo<eidos::Viewport>,
}

impl Slot {
    pub(crate) fn mount(ui: &mut Ui, emit: crate::HostOutput) -> Self {
        let scope = signal(None::<(String, u16)>);
        let active = scope.clone();
        let viewport = ui.viewport();
        let available = viewport.clone();
        let view = Rc::new(FooterView::mount(ui, move |intent| {
            let Some((space, width)) = active.get() else {
                return;
            };
            if !fits(available.get().width, width) {
                return;
            }
            let action = match intent.action {
                Action::LibraryDownloads => "libraryDownloads".into(),
                Action::Downloads => "downloads".into(),
                Action::Create => "create".into(),
                Action::SelectSpace(id) => format!("select|{id}"),
                Action::NewTab => return,
            };
            emit(
                format!(
                    "1|{}|{space}|{}|{action}",
                    intent.window, intent.presentation
                )
                .as_bytes(),
            );
        }));
        let current = scope.clone();
        let available = viewport.clone();
        let owner = Rc::downgrade(&view);
        let resize = eidos::effect(move || {
            // Grant changes validate synchronously in replace. Observe only resizing.
            let window = available.get().width;
            if eidos::untrack(|| current.get()).is_some_and(|(_, width)| !fits(window, width)) {
                current.set(None);
                if let Some(view) = owner.upgrade() {
                    view.apply(None);
                }
            }
        });
        Self {
            view,
            scope,
            _resize: resize,
            viewport,
        }
    }

    pub(crate) fn fill_available(&self, element: &Element) {
        let scope = self.scope.clone();
        // Without a footer, short lists keep their intrinsic height. Long lists
        // still need a bounded parent, even immediately after a footer action.
        element.style(move || {
            let grow = if scope.with(Option::is_some) { 1. } else { 0. };
            style! {grow:grow,shrink:1,min_height:0}
        });
    }

    pub(crate) fn constrain(&self, column: &Element, list: &Element) {
        self.fill_available(list);
        let scope = self.scope.clone();
        column.style(move || {
            if let Some(width) = scope.with(|s| s.as_ref().map(|(_, w)| *w)) {
                style! {width:f32::from(width),shrink:0}
            } else {
                Default::default()
            }
        });
    }

    pub(crate) fn retire(&self) {
        self.scope.set(None);
        self.view.apply(None);
    }

    pub(super) fn replace(&self, grant: Option<(Footer, u16)>) -> bool {
        // A root revision replaces the grant even for identical visible choices.
        self.retire();
        let Some((grant, width)) = grant else {
            return true;
        };
        if !fits(self.viewport.get().width, width) {
            return false;
        }
        let selected = grant.selected.clone();
        if !self.view.apply(Some(grant)) {
            return false;
        }
        self.scope.set(Some((selected, width)));
        true
    }
}
