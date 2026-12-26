//! Provider-neutral handoff for sealed browser data. The host selects a
//! trusted implementation explicitly and keeps a separate outbox per scope.
#![forbid(unsafe_code)]
use serde::{Deserialize, Serialize};

pub mod worker;

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Identity {
    pub origin: String,
    pub principal: [u8; 32],
    pub device: [u8; 32],
    pub revision: u64,
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Scope {
    pub identity: Identity,
    pub profile: u32,
    pub epoch: u64,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Error {
    Unavailable,
    Denied,
    Invalid,
    Conflict,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Envelope {
    nonce: String,
    ciphertext: String,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Batch {
    profile: u32,
    after: u32,
    append: Vec<Envelope>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Page {
    after: u32,
    entries: Vec<Envelope>,
}

fn valid(entries: &[Envelope]) -> bool {
    let hex = |s: &str| {
        s.bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
    };
    entries.len() <= 4
        && entries.iter().all(|e| {
            e.nonce.len() == 48
                && hex(&e.nonce)
                && (34..=2048).contains(&e.ciphertext.len())
                && e.ciphertext.len().is_multiple_of(2)
                && hex(&e.ciphertext)
        })
}

fn valid_origin(origin: &str) -> bool {
    let Some(host) = origin.strip_prefix("https://") else {
        return false;
    };
    host.len() <= 253
        && host.contains('.')
        && host.ends_with(|c: char| c.is_ascii_lowercase())
        && host.split('.').all(|label| {
            (1..=63).contains(&label.len())
                && !label.starts_with('-')
                && !label.ends_with('-')
                && label
                    .bytes()
                    .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
        })
}

/// Implement with a verified Tessera session and the provider's own service.
/// The provider must pin its authority, recheck scope when signing, and refuse
/// redirects. Never derive authority from a queued record or a UI flag.
pub trait Provider {
    fn verified_identity(&self) -> Option<Identity>;
    fn exchange(
        &self,
        scope: &Scope,
        body: Vec<u8>,
    ) -> impl Future<Output = Result<Vec<u8>, Error>>;
}

/// Bind when the host queues work, before selecting a live connection.
/// Persist this scope with the outbox. Never relabel queued work on sign-in.
pub struct Pending {
    scope: Scope,
    batch: Batch,
}

impl Scope {
    pub fn is_valid(&self) -> bool {
        valid_origin(&self.identity.origin)
            && self.identity.revision != 0
            && self.profile != 0
            && (1..=i64::MAX as u64).contains(&self.epoch)
    }
}

impl Pending {
    pub fn new(scope: Scope, sealed: &[u8]) -> Result<Self, Error> {
        if sealed.len() > 16384 || !scope.is_valid() {
            return Err(Error::Invalid);
        }
        let batch: Batch = serde_json::from_slice(sealed).map_err(|_| Error::Invalid)?;
        if batch.profile != scope.profile || !valid(&batch.append) {
            return Err(Error::Invalid);
        }
        Ok(Self { scope, batch })
    }

    /// Return a bounded page for the replica to authenticate before use.
    pub async fn send(&self, provider: &impl Provider) -> Result<Vec<u8>, Error> {
        self.exchange(provider, || true)
            .await
            .map(|(bytes, _)| bytes)
    }

    async fn exchange(
        &self,
        provider: &impl Provider,
        current: impl Fn() -> bool,
    ) -> Result<(Vec<u8>, usize), Error> {
        if provider.verified_identity().as_ref() != Some(&self.scope.identity) || !current() {
            return Err(Error::Denied);
        }
        #[derive(Serialize)]
        struct Request<'a> {
            epoch: u64,
            batch: &'a Batch,
        }
        let body = serde_json::to_vec(&Request {
            epoch: self.scope.epoch,
            batch: &self.batch,
        })
        .map_err(|_| Error::Invalid)?;
        let response = provider.exchange(&self.scope, body).await?;
        if provider.verified_identity().as_ref() != Some(&self.scope.identity) {
            return Err(Error::Denied);
        }
        if response.len() > 16384 {
            return Err(Error::Invalid);
        }
        let page: Page = serde_json::from_slice(&response).map_err(|_| Error::Invalid)?;
        if page.after != self.batch.after || !valid(&page.entries) {
            return Err(Error::Invalid);
        }
        Ok((response, page.entries.len()))
    }
}
