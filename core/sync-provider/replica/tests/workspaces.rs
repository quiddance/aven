//! Synthetic data only. The writer names are logical roles on the test host.
use aven_sync_lab::{Data, Envelope, Page, Pin, Placement, Workspace, Writer};
use aven_sync_provider::{
    Error, Identity, Provider, Scope,
    worker::{Binding, Collection, Journal, Permit, Progress, step},
};
use aven_sync_replica::{Replica, Store};
use serde::Deserialize;
use std::{
    cell::{Cell, RefCell},
    fs,
    io::Write,
    path::PathBuf,
    task::{Context, Poll, Waker},
};
use tempfile::NamedTempFile;

const TEST_KEY: [u8; 32] = [42; 32];

fn binding(writer: Writer) -> Binding {
    Binding {
        scope: Scope {
            identity: Identity {
                origin: "https://sync.example".into(),
                principal: [1; 32],
                device: [if writer == Writer::Mac { 2 } else { 3 }; 32],
                revision: 1,
            },
            profile: 7,
            epoch: 1,
        },
        collection: Collection::Workspace,
    }
}

// No real credentials. Each test has exclusive access to a temporary folder.
// The workspace is derived entirely from the sealed local journal.
#[derive(Clone)]
struct FileStore(PathBuf);
type Client = Replica<Workspace, FileStore>;

impl Store<Workspace> for FileStore {
    const COLLECTION: Collection = Collection::Workspace;

    fn replace(
        &mut self,
        prior: Option<u64>,
        expected: &Binding,
        bytes: &[u8],
        _: &Workspace,
    ) -> Result<(), Error> {
        #[derive(Deserialize)]
        struct Header {
            binding: Binding,
            revision: u64,
        }
        let actual = match fs::read(&self.0) {
            Ok(data) => {
                let header: Header = serde_json::from_slice(&data).map_err(|_| Error::Invalid)?;
                if &header.binding != expected {
                    return Err(Error::Denied);
                }
                Some(header.revision)
            }
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => None,
            Err(_) => return Err(Error::Unavailable),
        };
        if actual != prior {
            return Err(Error::Conflict);
        }
        let mut temp = NamedTempFile::new_in(self.0.parent().unwrap()).unwrap();
        temp.write_all(bytes).unwrap();
        temp.as_file().sync_all().unwrap();
        temp.persist(&self.0).unwrap();
        Ok(())
    }
}

#[derive(Default)]
struct Relay {
    log: RefCell<Vec<Envelope>>,
    offline: Cell<bool>,
    lose_reply: Cell<bool>,
    hold_ack: Cell<bool>,
}

struct Connection<'a>(&'a Relay, Writer);

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Wire {
    epoch: u64,
    batch: Batch,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Batch {
    profile: u32,
    after: usize,
    append: Vec<Envelope>,
}

impl Provider for Connection<'_> {
    fn verified_identity(&self) -> Option<Identity> {
        Some(binding(self.1).scope.identity)
    }

    async fn exchange(&self, scope: &Scope, bytes: Vec<u8>) -> Result<Vec<u8>, Error> {
        assert!(*scope == binding(self.1).scope);
        if self.0.offline.get() {
            return Err(Error::Unavailable);
        }
        let Wire { epoch, batch } = serde_json::from_slice(&bytes).unwrap();
        assert_eq!((epoch, batch.profile), (1, 7));
        assert!(batch.append.len() <= 4);
        let mut log = self.0.log.borrow_mut();
        for item in batch.append {
            if let Some(prior) = log.iter().find(|entry| entry.nonce == item.nonce) {
                assert_eq!(prior, &item);
            } else {
                log.push(item);
            }
        }
        if self.0.lose_reply.replace(false) {
            return Err(Error::Unavailable);
        }
        let page = if self.0.hold_ack.replace(false) { 0 } else { 4 };
        let entries: Vec<_> = log.iter().skip(batch.after).take(page).collect();
        Ok(
            serde_json::to_vec(&serde_json::json!({"after": batch.after, "entries": entries}))
                .unwrap(),
        )
    }
}

fn turn(client: &mut Client, relay: &Relay, writer: Writer) -> Result<Progress, Error> {
    let connection = Connection(relay, writer);
    let scope = binding(writer);
    let permit = Permit {
        binding: &scope,
        is_current: &|| true,
    };
    match std::pin::pin!(step(client, &connection, permit))
        .poll(&mut Context::from_waker(Waker::noop()))
    {
        Poll::Ready(result) => result,
        Poll::Pending => panic!("in-memory relay unexpectedly suspended"),
    }
}

fn drain(client: &mut Client, relay: &Relay, writer: Writer) {
    for _ in 0..10 {
        if turn(client, relay, writer) == Ok(Progress::Idle) {
            return;
        }
    }
    panic!("did not drain in ten bounded turns")
}

#[test]
fn two_writers_merge_offline_edits_and_retry_without_duplicates() {
    use Writer::{Mac, Windows};
    let root = tempfile::tempdir().unwrap();
    let local = FileStore(root.path().join("windows"));
    let remote = FileStore(root.path().join("mac"));
    let relay = Relay::default();
    let mut win = Client::create(binding(Windows), Windows, TEST_KEY, local.clone()).unwrap();
    let mut mac = Client::create(binding(Mac), Mac, TEST_KEY, remote).unwrap();
    let space = win
        .edit(Data::Space {
            name: "Research".into(),
            rank: 0,
        })
        .unwrap();
    let folder = win
        .edit(Data::Folder {
            space,
            name: "Sources".into(),
            rank: 0,
        })
        .unwrap();
    let pin = win
        .edit(Data::Tab {
            title: "Pinned".into(),
            page: Page::Docs,
            placement: Placement {
                space,
                rank: 1,
                pin: Some(Pin {
                    saved: Page::Docs,
                    folder: None,
                }),
            },
        })
        .unwrap();
    let ordinary = win
        .edit(Data::Tab {
            title: "Other".into(),
            page: Page::News,
            placement: Placement {
                space,
                rank: 2,
                pin: None,
            },
        })
        .unwrap();
    win.edit(Data::Color {
        space,
        value: "blue".into(),
    })
    .unwrap();
    assert!(
        !String::from_utf8(fs::read(&local.0).unwrap())
            .unwrap()
            .contains("Research")
    );
    relay.hold_ack.set(true);
    let before = win.request().unwrap();
    assert_eq!(turn(&mut win, &relay, Windows), Ok(Progress::AwaitingAck));
    assert_eq!(win.request().unwrap(), before);
    relay.lose_reply.set(true);
    assert_eq!(turn(&mut win, &relay, Windows), Err(Error::Unavailable));
    assert_eq!(win.request().unwrap(), before);
    drain(&mut win, &relay, Windows);
    drain(&mut mac, &relay, Mac);
    assert_eq!(relay.log.borrow().len(), 5);
    assert_eq!(mac.view().unwrap(), win.view().unwrap());
    assert_eq!(mac.view().unwrap().root_pins(space), vec![folder, pin]);

    relay.offline.set(true);
    win.edit(Data::Location {
        tab: pin,
        placement: Placement {
            space,
            rank: 0,
            pin: Some(Pin {
                saved: Page::Docs,
                folder: Some(folder),
            }),
        },
    })
    .unwrap();
    mac.edit(Data::Label {
        item: pin,
        value: "Team".into(),
    })
    .unwrap();
    for (client, page) in [(&mut mac, Page::Issues), (&mut win, Page::Calendar)] {
        client
            .edit(Data::Destination {
                tab: ordinary,
                page,
                replaces: [ordinary].into(),
            })
            .unwrap();
    }
    assert_eq!(turn(&mut win, &relay, Windows), Err(Error::Unavailable));
    let retry = win.request().unwrap();
    drop(win);
    let bytes = fs::read(&local.0).unwrap();
    assert!(matches!(
        Client::reopen(&binding(Mac), Windows, TEST_KEY, local.clone(), &bytes),
        Err(Error::Denied)
    ));
    let mut win = Client::reopen(&binding(Windows), Windows, TEST_KEY, local, &bytes).unwrap();
    assert_eq!(win.request().unwrap(), retry);
    relay.offline.set(false);
    drain(&mut mac, &relay, Mac);
    drain(&mut win, &relay, Windows);
    drain(&mut mac, &relay, Mac);
    let view = win.view().unwrap();
    assert_eq!(view, mac.view().unwrap());
    assert_eq!(view.tabs[&pin].title, "Team");
    assert_eq!(
        view.tabs[&pin].placement.pin.as_ref().unwrap().folder,
        Some(folder)
    );
    assert_eq!(view.tabs[&ordinary].destinations.len(), 2);
    assert_eq!(view.tabs.len(), 2);

    mac.edit(Data::Tombstone { item: folder }).unwrap();
    win.edit(Data::Tombstone { item: ordinary }).unwrap();
    drain(&mut win, &relay, Windows);
    drain(&mut mac, &relay, Mac);
    drain(&mut win, &relay, Windows);
    let view = win.view().unwrap();
    assert_eq!(view, mac.view().unwrap());
    assert_eq!(view.root_pins(space), vec![pin]);
    assert_eq!(view.tabs.len(), 1);
    assert_eq!(relay.log.borrow().len(), 11);
}

#[test]
fn old_workspaces_stale_writers_and_unsupported_settings_fail_closed() {
    let directory = tempfile::tempdir().unwrap();
    let store = FileStore(directory.path().join("shared"));
    let owner = binding(Writer::Windows);
    let mut other = owner.clone();
    other.collection = Collection::DefaultFontSize;
    assert!(matches!(
        Client::create(other, Writer::Windows, TEST_KEY, store.clone()),
        Err(Error::Denied)
    ));
    assert!(!store.0.exists());
    assert!(matches!(
        Client::reopen(
            &owner,
            Writer::Windows,
            TEST_KEY,
            store.clone(),
            br#"{"spaces":[]}"#
        ),
        Err(Error::Invalid)
    ));
    assert!(!store.0.exists());
    let mut client =
        Client::create(owner.clone(), Writer::Windows, TEST_KEY, store.clone()).unwrap();
    let old = fs::read(&store.0).unwrap();
    let mut stale = Client::reopen(&owner, Writer::Windows, TEST_KEY, store.clone(), &old).unwrap();
    let prepared = stale.prepare(br#"{"after":0,"entries":[]}"#).unwrap();
    assert_eq!(client.commit(prepared), Err(Error::Conflict));
    let change = Data::Space {
        name: "Local".into(),
        rank: 0,
    };
    let space = client.edit(change.clone()).unwrap();
    let saved = fs::read(&store.0).unwrap();
    assert_eq!(stale.edit(change), Err(Error::Conflict));
    assert!(stale.view().unwrap().spaces.is_empty());
    assert_eq!(
        client.edit(Data::Tab {
            title: "Transient navigation".into(),
            page: Page::Inbox,
            placement: Placement {
                space,
                rank: 0,
                pin: Some(Pin {
                    saved: Page::Docs,
                    folder: None
                }),
            },
        }),
        Err(Error::Invalid)
    );
    assert!(client.view().unwrap().tabs.is_empty());
    assert_eq!(fs::read(&store.0).unwrap(), saved);
}

#[test]
fn same_revision_does_not_authorize_a_different_store() {
    let directory = tempfile::tempdir().unwrap();
    let original = FileStore(directory.path().join("original"));
    let foreign = FileStore(directory.path().join("foreign"));
    let owner = binding(Writer::Windows);
    Client::create(owner.clone(), Writer::Windows, TEST_KEY, original.clone()).unwrap();
    Client::create(binding(Writer::Mac), Writer::Mac, TEST_KEY, foreign.clone()).unwrap();
    let saved = fs::read(&foreign.0).unwrap();
    let mut misplaced = Client::reopen(
        &owner,
        Writer::Windows,
        TEST_KEY,
        foreign.clone(),
        &fs::read(&original.0).unwrap(),
    )
    .unwrap();
    assert_eq!(
        misplaced.edit(Data::Space {
            name: "Local".into(),
            rank: 0
        }),
        Err(Error::Denied)
    );
    assert_eq!(fs::read(&foreign.0).unwrap(), saved);
    assert!(misplaced.view().unwrap().spaces.is_empty());
    let invalid = FileStore(directory.path().to_owned());
    assert!(matches!(
        Client::create(owner, Writer::Windows, TEST_KEY, invalid),
        Err(Error::Unavailable)
    ));
}
