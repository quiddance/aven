//! Owner-projected switches only. The view never receives saved details or profile identities.
use crate::preferences::{Binding, Group};
use aven_desktop_identity::Id;
use eidos::{style, Ui};
use serde::{Deserialize, Deserializer};

#[derive(Clone, Copy, Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct Switch {
    checked: bool,
    enabled: bool,
}

// Omission hides a switch. Require a named object so a positional array
// cannot accidentally exchange a saved value and the owner's permission.
fn switch<'de, D: Deserializer<'de>>(data: D) -> Result<Option<Switch>, D::Error> {
    struct Named;
    impl<'de> serde::de::Visitor<'de> for Named {
        type Value = Switch;
        fn expecting(&self, out: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
            out.write_str("a switch object")
        }
        fn visit_map<M: serde::de::MapAccess<'de>>(self, map: M) -> Result<Switch, M::Error> {
            Switch::deserialize(serde::de::value::MapAccessDeserializer::new(map))
        }
    }
    data.deserialize_map(Named).map(Some)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    #[serde(default, deserialize_with = "switch")]
    password_suggestions: Option<Switch>,
    #[serde(default, deserialize_with = "switch")]
    offer_to_save_passwords: Option<Switch>,
    #[serde(default, deserialize_with = "switch")]
    automatic_sign_in: Option<Switch>,
    #[serde(default, deserialize_with = "switch")]
    fill_addresses: Option<Switch>,
    #[serde(default, deserialize_with = "switch")]
    fill_payment_methods: Option<Switch>,
}

#[derive(Clone, PartialEq)]
struct Row {
    field: &'static str,
    title: &'static str,
    state: Switch,
}

#[derive(Clone, PartialEq)]
struct Controls {
    mac: bool,
    passwords: Vec<Row>,
    forms: Vec<Row>,
}

fn rows<const N: usize>(items: [(&'static str, &'static str, Option<Switch>); N]) -> Vec<Row> {
    items
        .into_iter()
        .filter_map(|(field, title, state)| {
            state.map(|state| Row {
                field,
                title,
                state,
            })
        })
        .collect()
}

const SECURE: &str =
    "Password saving and filling are available on secure sites in regular windows.";
const SUGGESTIONS: &str =
    "Use Autofill in Page Actions for saved logins. Some logins also appear in sign-in forms.";

fn caption(ui: &mut Ui, text: &'static str) {
    ui.text(move || text.into())
        .style(|| style! {secondary_text: true});
}

fn render(ui: &mut Ui, controls: Controls, binding: Binding) -> impl Fn() -> bool {
    let has_passwords = !controls.passwords.is_empty();
    for row in controls.passwords {
        binding.toggle(
            ui,
            row.title,
            row.field,
            row.state.checked,
            row.state.enabled,
        );
        if controls.mac && row.field == "passwordSuggestions" {
            caption(ui, SUGGESTIONS);
        }
    }
    if controls.mac && has_passwords {
        caption(ui, SECURE);
    }
    if has_passwords && !controls.forms.is_empty() {
        ui.text(|| "Form autofill".into()).accessibility_heading(2);
    }
    for row in controls.forms {
        binding.toggle(
            ui,
            row.title,
            row.field,
            row.state.checked,
            row.state.enabled,
        );
    }
    if !controls.mac && has_passwords {
        caption(ui, SECURE);
    }
    || true
}

pub struct AutofillControls(Group<Controls>);

impl AutofillControls {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::<Controls>::mount(
            ui,
            window,
            session,
            emit,
            |controls| {
                if !controls.passwords.is_empty() {
                    "Passwords"
                } else {
                    "Form autofill"
                }
            },
            render,
        )
        .map(Self)
    }

    pub fn reveal(&self, revision: u64) -> bool {
        self.0.reveal(revision)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, |owner, data| {
            let f: Frame = serde_json::from_slice(data).ok()?;
            if !owner.matches(f.version, f.window, f.session, f.revision) {
                return None;
            }
            let mac = match f.style.as_str() {
                "mac" => true,
                "windows" => false,
                _ => return None,
            };
            let sign_in = if mac {
                "Allow automatic sign-in on websites"
            } else {
                "Sign in automatically"
            };
            let passwords = rows([
                (
                    "passwordSuggestions",
                    "Show built-in password suggestions",
                    f.password_suggestions,
                ),
                (
                    "offerToSavePasswords",
                    "Offer to save passwords",
                    f.offer_to_save_passwords,
                ),
                ("automaticSignIn", sign_in, f.automatic_sign_in),
            ]);
            let forms = rows([
                (
                    "fillAddresses",
                    "Fill addresses and contact details",
                    f.fill_addresses,
                ),
                (
                    "fillPaymentMethods",
                    "Fill payment methods",
                    f.fill_payment_methods,
                ),
            ]);
            (!passwords.is_empty() || !forms.is_empty()).then_some(Controls {
                mac,
                passwords,
                forms,
            })
        })
    }
}
