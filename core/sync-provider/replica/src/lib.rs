//! Optional integration for isolated hosts. No browser activation, storage
//! defaults or provider discovery. Only use synthetic data with the lab replica.
#![forbid(unsafe_code)]

use aven_sync_provider::{
    Error,
    worker::{Binding, Collection, Journal},
};
use qd_sync::{Draft, Key, Model};
use serde::{Deserialize, Serialize};
use std::sync::Arc;

/// Stored together *inside* the host's protected local transaction. Metadata
/// must be authenticated by that store. A bare or legacy journal has no owner.
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Checkpoint {
    binding: Binding,
    domain: String,
    revision: u64,
    journal: String,
}

/// The host holds the single-writer lease. Compare the prior revision (None
/// means create only), recheck local authority and durably save both the
/// projection and the protected checkpoint before publishing either one.
pub trait Store<M> {
    const COLLECTION: Collection;
    fn replace(
        &mut self,
        prior: Option<u64>,
        binding: &Binding,
        checkpoint: &[u8],
        view: &M,
    ) -> Result<(), Error>;
}

pub struct Replica<M: Model, S> {
    instance: Arc<()>,
    state: Checkpoint,
    writer: M::Writer,
    key: Key,
    store: S,
}

pub struct Prepared<M: Model> {
    instance: Arc<()>,
    revision: u64,
    draft: Draft<M>,
}

impl<M: Model, S: Store<M>> Replica<M, S> {
    /// The experimental replica replays the whole history. Bound the local
    /// checkpoint instead of silently truncating an outbox or dropping edits.
    const LIMIT: usize = 4 * 1024 * 1024;

    pub fn create(binding: Binding, writer: M::Writer, key: Key, store: S) -> Result<Self, Error> {
        if binding.collection != S::COLLECTION || !binding.scope.is_valid() {
            return Err(Error::Denied);
        }
        let draft = Draft::new(binding.scope.profile, writer, key);
        let mut replica = Self {
            instance: Arc::new(()),
            state: Checkpoint {
                binding,
                revision: 0,
                domain: M::DOMAIN.into(),
                journal: String::new(),
            },
            writer,
            key,
            store,
        };
        replica.save(draft)?;
        Ok(replica)
    }

    /// Caller supplies an already authenticated, bounded local checkpoint and
    /// independently verified expected binding. Never fall back to create.
    pub fn reopen(
        expected: &Binding,
        writer: M::Writer,
        key: Key,
        store: S,
        bytes: &[u8],
    ) -> Result<Self, Error> {
        if bytes.len() > Self::LIMIT {
            return Err(Error::Invalid);
        }
        let state: Checkpoint = serde_json::from_slice(bytes).map_err(|_| Error::Invalid)?;
        if !expected.scope.is_valid()
            || expected.collection != S::COLLECTION
            || &state.binding != expected
            || state.domain != M::DOMAIN
            || state.revision == 0
        {
            return Err(Error::Denied);
        }
        let replica = Self {
            instance: Arc::new(()),
            state,
            writer,
            key,
            store,
        };
        replica.draft()?;
        Ok(replica)
    }

    fn draft(&self) -> Result<Draft<M>, Error> {
        Draft::restore(
            self.state.binding.scope.profile,
            self.writer,
            self.key,
            self.state.journal.as_bytes(),
        )
        .map_err(|_| Error::Invalid)
    }

    fn save(&mut self, draft: Draft<M>) -> Result<(), Error> {
        let revision = self.state.revision.checked_add(1).ok_or(Error::Invalid)?;
        let next = Checkpoint {
            binding: self.state.binding.clone(),
            revision,
            domain: M::DOMAIN.into(),
            journal: String::from_utf8(draft.checkpoint().map_err(|_| Error::Invalid)?)
                .map_err(|_| Error::Invalid)?,
        };
        let bytes = serde_json::to_vec(&next).map_err(|_| Error::Invalid)?;
        if bytes.len() > Self::LIMIT {
            return Err(Error::Invalid);
        }
        let view = draft.view().map_err(|_| Error::Invalid)?;
        self.store.replace(
            (self.state.revision > 0).then_some(self.state.revision),
            &next.binding,
            &bytes,
            &view,
        )?;
        self.state = next;
        Ok(())
    }

    pub fn view(&self) -> Result<M, Error> {
        self.draft()?.view().map_err(|_| Error::Invalid)
    }

    /// Only a validated, selected model change reaches the local transaction.
    pub fn edit(&mut self, change: M::Change) -> Result<M::Version, Error> {
        let mut draft = self.draft()?;
        let version = draft.put(change).map_err(|_| Error::Invalid)?;
        self.save(draft)?;
        Ok(version)
    }
}

impl<M: Model, S: Store<M>> Journal for Replica<M, S> {
    type Prepared = Prepared<M>;

    fn binding(&self) -> &Binding {
        &self.state.binding
    }

    fn request(&self) -> Result<Vec<u8>, Error> {
        serde_json::to_vec(&self.draft()?.request()).map_err(|_| Error::Invalid)
    }

    fn prepare(&self, reply: &[u8]) -> Result<Self::Prepared, Error> {
        let mut draft = self.draft()?;
        draft
            .receive(serde_json::from_slice(reply).map_err(|_| Error::Invalid)?)
            .map_err(|_| Error::Invalid)?;
        Ok(Prepared {
            revision: self.state.revision,
            instance: self.instance.clone(),
            draft,
        })
    }

    fn commit(&mut self, next: Self::Prepared) -> Result<(), Error> {
        if next.revision != self.state.revision || !Arc::ptr_eq(&next.instance, &self.instance) {
            return Err(Error::Conflict);
        }
        self.save(next.draft)
    }
}
