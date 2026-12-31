use super::WINDOW;
use aven_desktop_identity::Id;
use aven_settings_view::general::Sessions;
use serde_json::{json, Value};

pub fn id(i: u8) -> Id {
    Id::try_from(format!("AAAAAAAA-BBBB-CCCC-DDDD-{i:012}")).unwrap()
}
pub fn sessions() -> Sessions {
    Sessions::new(id(3), id(4), id(5)).unwrap()
}
pub fn groups(n: u64) -> [Vec<u8>; 3] {
    let make = |session, mut f: Value| {
        f["version"] = json!(1);
        f["window"] = json!(WINDOW);
        f["session"] = json!(id(session).as_str());
        f["revision"] = json!(n);
        serde_json::to_vec(&f).unwrap()
    };
    [
        make(
            3,
            json!({"restore":true,"warn":true,"canRestore":true,"canWarn":true}),
        ),
        make(4, json!({"position":"left"})),
        make(5, json!({"layout":"list","count":5,"scope":"allSpaces"})),
    ]
}
