//! Canonical UUID strings emitted by the Swift desktop bridge.
use serde::Deserialize;

#[derive(Deserialize, PartialEq, Eq, Hash)]
#[serde(try_from = "String")]
pub struct Id(String);

impl TryFrom<String> for Id {
    type Error = &'static str;

    fn try_from(value: String) -> Result<Self, Self::Error> {
        if value.len() != 36
            || !value.bytes().enumerate().all(|(i, b)| match i {
                8 | 13 | 18 | 23 => b == b'-',
                _ => b.is_ascii_digit() || (b'A'..=b'F').contains(&b),
            })
        {
            return Err("invalid desktop identity");
        }
        Ok(Self(value))
    }
}

impl Id {
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

#[cfg(test)]
mod tests {
    use super::Id;

    #[test]
    fn accepts_only_the_canonical_uppercase_form() {
        let value = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
        assert_eq!(Id::try_from(value.to_owned()).unwrap().as_str(), value);
        for malformed in [
            value.to_lowercase(),
            value.replace('-', ""),
            value.replace('-', "_"),
            value.replace('D', "G"),
            format!("{value} "),
        ] {
            assert!(Id::try_from(malformed).is_err());
        }
    }
}
