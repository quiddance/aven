use aven_sync_provider::{
    Error, Identity, Provider, Scope,
    worker::{Binding, Collection, Journal, Permit, Progress, step},
};
use std::{
    cell::Cell,
    task::{Context, Poll, Waker},
};

fn binding() -> Binding {
    Binding {
        scope: Scope {
            identity: Identity {
                origin: "https://sync.example".into(),
                device: [1; 32],
                principal: [2; 32],
                revision: 1,
            },
            profile: 1,
            epoch: 1,
        },
        collection: Collection::Workspace,
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Stop {
    Never,
    Before,
    Read,
    Reply,
    Prepared,
    CommitFails,
    Pending,
}

struct Store<'a> {
    binding: Binding,
    stop: Stop,
    current: &'a Cell<bool>,
    committed: bool,
    prepared: Cell<bool>,
}

impl Journal for Store<'_> {
    type Prepared = ();

    fn binding(&self) -> &Binding {
        &self.binding
    }

    fn request(&self) -> Result<Vec<u8>, Error> {
        if self.stop == Stop::Read {
            self.current.set(false);
        }
        Ok(br#"{"profile":1,"after":0,"append":[]}"#.to_vec())
    }

    fn prepare(&self, _: &[u8]) -> Result<(), Error> {
        self.prepared.set(true);
        if self.stop == Stop::Prepared {
            self.current.set(false);
        }
        Ok(())
    }

    fn commit(&mut self, _: ()) -> Result<(), Error> {
        if self.stop == Stop::CommitFails {
            return Err(Error::Conflict);
        }
        self.committed = true;
        Ok(())
    }
}

struct Service<'a> {
    stop: Stop,
    current: &'a Cell<bool>,
    sent: Cell<bool>,
}

impl Provider for Service<'_> {
    fn verified_identity(&self) -> Option<Identity> {
        Some(binding().scope.identity)
    }

    async fn exchange(&self, _: &Scope, _: Vec<u8>) -> Result<Vec<u8>, Error> {
        self.sent.set(true);
        if self.stop == Stop::Pending {
            std::future::pending::<()>().await;
        }
        if self.stop == Stop::Reply {
            self.current.set(false);
        }
        Ok(serde_json::to_vec(&serde_json::json!({
            "after": 0, "entries": [{"nonce": "ab".repeat(24), "ciphertext": "cd".repeat(17)}]
        }))
        .unwrap())
    }
}

fn run(approved: &Binding, stop: Stop) -> Poll<Result<Progress, Error>> {
    let current = Cell::new(stop != Stop::Before);
    let mut journal = Store {
        binding: binding(),
        stop,
        current: &current,
        committed: false,
        prepared: Cell::new(false),
    };
    let service = Service {
        stop,
        current: &current,
        sent: Cell::new(false),
    };
    let permit = Permit {
        binding: approved,
        is_current: &|| current.get(),
    };
    let result = std::pin::pin!(step(&mut journal, &service, permit))
        .poll(&mut Context::from_waker(Waker::noop()));
    let authorized = *approved == binding();
    assert_eq!(
        service.sent.get(),
        authorized && !matches!(stop, Stop::Before | Stop::Read)
    );
    assert_eq!(
        journal.prepared.get(),
        authorized && matches!(stop, Stop::Prepared | Stop::CommitFails | Stop::Never)
    );
    assert_eq!(journal.committed, authorized && stop == Stop::Never);
    result
}

#[test]
fn changing_any_binding_field_blocks_the_original_queue() {
    for i in 0..7 {
        let mut changed = binding();
        match i {
            0 => changed.scope.identity.origin = "https://other.example".into(),
            1 => changed.scope.identity.principal = [3; 32],
            2 => changed.scope.identity.device = [4; 32],
            3 => changed.scope.identity.revision += 1,
            4 => changed.scope.profile += 1,
            5 => changed.scope.epoch += 1,
            _ => changed.collection = Collection::DefaultFontSize,
        }
        assert_eq!(run(&changed, Stop::Never), Poll::Ready(Err(Error::Denied)));
    }
}

#[test]
fn revoked_or_cancelled_work_never_publishes() {
    for stop in [Stop::Before, Stop::Read, Stop::Reply, Stop::Prepared] {
        assert_eq!(run(&binding(), stop), Poll::Ready(Err(Error::Denied)));
    }
    assert_eq!(run(&binding(), Stop::Pending), Poll::Pending);
    assert_eq!(
        run(&binding(), Stop::CommitFails),
        Poll::Ready(Err(Error::Conflict))
    );
    assert_eq!(
        run(&binding(), Stop::Never),
        Poll::Ready(Ok(Progress::Committed { entries: 1 }))
    );
}
