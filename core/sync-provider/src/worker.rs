//! One bounded exchange for the host's single-writer scheduler. This module
//! owns no network client, credentials, timer or default data selection.

use crate::{Error, Pending, Provider, Scope};
use serde::{Deserialize, Serialize};

/// Each choice needs its own collection, key and typed replica. An adapter
/// may only expose a choice its model can validate on both read and write.
#[derive(Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum Collection {
    Workspace,
    DefaultFontSize,
}

/// Persist inside the host's authenticated local checkpoint. Never infer the
/// owner of an existing queue from whoever happens to be signed in today.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Binding {
    pub scope: Scope,
    pub collection: Collection,
}

/// The host supplies an exclusive journal for the duration of a turn.
/// A prepared page must be authenticated and projected on a detached draft.
/// Commit checks the local store revision, atomically replaces the checkpoint
/// and workspace, and only then publishes. Failure leaves both unchanged.
pub trait Journal {
    type Prepared;

    fn binding(&self) -> &Binding;
    fn request(&self) -> Result<Vec<u8>, Error>;
    fn prepare(&self, reply: &[u8]) -> Result<Self::Prepared, Error>;
    fn commit(&mut self, next: Self::Prepared) -> Result<(), Error>;
}

/// Borrowed for a single turn. The host must issue fresh authority after
/// suspension, account changes or edits to the opt-in selection. The callback
/// tests the original permit including expiration and cancellation, even if
/// the same account and preference have since been re-enabled.
pub struct Permit<'a> {
    pub binding: &'a Binding,
    pub is_current: &'a dyn Fn() -> bool,
}

impl Permit<'_> {
    fn check(&self, journal: &impl Journal, provider: &impl Provider) -> Result<(), Error> {
        if self.binding != journal.binding()
            || !self.binding.scope.is_valid()
            || provider.verified_identity().as_ref() != Some(&self.binding.scope.identity)
            || !(self.is_current)()
        {
            return Err(Error::Denied);
        }
        Ok(())
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum Progress {
    Idle,
    AwaitingAck,
    Committed { entries: usize },
}

/// Advance at most one page. Host storage and signing each enforce their
/// own final authorization under their respective transaction boundaries.
/// Dropping the future during exchange leaves the existing outbox intact.
pub async fn step(
    journal: &mut impl Journal,
    provider: &impl Provider,
    permit: Permit<'_>,
) -> Result<Progress, Error> {
    permit.check(journal, provider)?;
    let pending = Pending::new(permit.binding.scope.clone(), &journal.request()?)?;
    let (response, entries) = pending
        .exchange(provider, || {
            permit.binding == journal.binding() && (permit.is_current)()
        })
        .await?;
    permit.check(journal, provider)?;
    if entries == 0 {
        return Ok(if pending.batch.append.is_empty() {
            Progress::Idle
        } else {
            Progress::AwaitingAck
        });
    }

    let next = journal.prepare(&response)?;
    permit.check(journal, provider)?;
    journal.commit(next)?;
    Ok(Progress::Committed { entries })
}
