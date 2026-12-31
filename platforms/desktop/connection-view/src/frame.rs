use aven_desktop_identity::Id;
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Frame {
    version: u8,
    window: Id,
    pub token: Id,
    pub security: u8,
    pub symbol: String,
    pub title: String,
    pub detail: String,
    pub inspect: bool,
}

impl Frame {
    pub fn decode(data: &[u8], window: &Id) -> Option<Self> {
        if data.len() > 1 << 20 || !data.trim_ascii_start().starts_with(b"{") {
            return None;
        }
        let frame: Self = serde_json::from_slice(data).ok()?;
        // The Swift owner supplies the security verdict and authorizes inspection.
        (frame.version == 1
            && &frame.window == window
            && frame.security <= 3
            && crate::SYMBOLS.contains(&frame.symbol.as_str())
            && !frame.title.trim().is_empty()
            && [&frame.title, &frame.detail]
                .iter()
                .all(|s| s.len() <= 4096 && !s.chars().any(char::is_control)))
        .then_some(frame)
    }

    pub fn tooltip(&self) -> String {
        let mut text = self.title.clone();
        if !self.detail.is_empty() {
            text.push('\n');
            text.push_str(&self.detail);
        }
        if self.inspect {
            text.push_str("\nView Certificate");
        }
        text
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{json, Value};

    const DATA: &str = include_str!("../tests/fixtures/connection-v1.jsonl");
    fn owner() -> Id {
        Id::try_from("AAAAAAAA-BBBB-CCCC-DDDD-000000000001".to_owned()).unwrap()
    }

    #[test]
    fn swift_vocabulary_and_passive_variants() {
        assert_eq!(DATA.lines().count(), 10);
        for line in DATA.lines() {
            let frame = Frame::decode(line.as_bytes(), &owner()).unwrap();
            assert_eq!(
                frame.tooltip().ends_with("\nView Certificate"),
                frame.inspect
            );
            let mut passive: Value = serde_json::from_str(line).unwrap();
            passive["inspect"] = json!(false);
            assert!(Frame::decode(&serde_json::to_vec(&passive).unwrap(), &owner()).is_some());
        }
    }

    #[test]
    fn rejects_malformed_content() {
        let raw = DATA.lines().next().unwrap();
        let source: Value = serde_json::from_str(raw).unwrap();
        for (key, value) in [
            ("token", json!("bad")),
            ("window", source["token"].clone()),
            ("symbol", json!("unapproved")),
            ("security", json!(4)),
            ("version", json!(2)),
            ("title", json!("  ")),
            ("detail", json!("x\0")),
            ("title", json!("x".repeat(4097))),
            ("inspect", json!(1)),
            ("url", json!("unexpected")),
        ] {
            let mut bad = source.clone();
            bad[key] = value;
            assert!(Frame::decode(&serde_json::to_vec(&bad).unwrap(), &owner()).is_none());
        }
        assert!(Frame::decode(
            raw.replacen('{', r#"{"version":1,"#, 1).as_bytes(),
            &owner()
        )
        .is_none());
        assert!(Frame::decode(&[255], &owner()).is_none());
        assert!(Frame::decode(&vec![b' '; (1 << 20) + 1], &owner()).is_none());
    }
}
