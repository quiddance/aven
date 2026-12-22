//! Minimal stand-in for a separately supplied identity implementation.
use aven_sync_provider::{Error, Identity, Pending, Provider, Scope};
use std::{
    cell::RefCell,
    task::{Context, Poll, Waker},
};

struct Independent {
    current: RefCell<Option<Identity>>,
    requests: RefCell<Vec<Vec<u8>>>,
    disconnect: bool,
}

impl Provider for Independent {
    fn verified_identity(&self) -> Option<Identity> {
        self.current.borrow().clone()
    }

    async fn exchange(&self, scope: &Scope, body: Vec<u8>) -> Result<Vec<u8>, Error> {
        assert_eq!(scope.identity.origin, "https://sync.example");
        self.requests.borrow_mut().push(body);
        if self.disconnect {
            self.current.borrow_mut().take();
        }
        Ok(br#"{"after":3,"entries":[]}"#.to_vec())
    }
}

fn scope() -> Scope {
    Scope {
        identity: Identity {
            origin: "https://sync.example".into(),
            principal: [1; 32],
            device: [2; 32],
            revision: 4,
        },
        profile: 7,
        epoch: 1,
    }
}

fn independent() -> Independent {
    Independent {
        current: RefCell::new(Some(scope().identity)),
        requests: RefCell::default(),
        disconnect: false,
    }
}

// This fixture never suspends or starts a transport.
fn run<T>(future: impl Future<Output = T>) -> T {
    match std::pin::pin!(future).poll(&mut Context::from_waker(Waker::noop())) {
        Poll::Ready(value) => value,
        Poll::Pending => panic!("unexpected asynchronous I/O"),
    }
}
const PULL: &[u8] = br#"{"profile":7,"after":3,"append":[]}"#;

#[test]
fn independent_provider_needs_no_managed_account() {
    let service = independent();
    let pull = Pending::new(scope(), PULL).unwrap();
    assert!(run(pull.send(&service)).is_ok());
    assert_eq!(
        service.requests.borrow()[0],
        br#"{"epoch":1,"batch":{"profile":7,"after":3,"append":[]}}"#
    );
}

#[test]
fn reject_account_or_provider_change_before_delivery_and_after_reply() {
    let pull = Pending::new(scope(), PULL).unwrap();
    let mut service = independent();
    for field in 0..4 {
        let mut changed = scope().identity;
        match field {
            0 => changed.origin = "https://different.example".into(),
            1 => changed.device = [4; 32],
            2 => changed.principal = [5; 32],
            _ => changed.revision += 1,
        }
        service.current.replace(Some(changed));
        assert_eq!(run(pull.send(&service)), Err(Error::Denied));
    }
    assert!(service.requests.borrow().is_empty());
    service.current.replace(Some(scope().identity));
    service.disconnect = true;
    assert_eq!(run(pull.send(&service)), Err(Error::Denied));
}

#[test]
fn reject_routing_overrides_and_action_fields() {
    for origin in [
        "http://sync.example",
        "https://sync.example:443",
        "https://sync.example/",
        "https://x@sync.example",
    ] {
        let mut invalid = scope();
        invalid.identity.origin = origin.into();
        assert!(Pending::new(invalid, PULL).is_err());
    }
    for body in [
        r#"{"profile":9,"after":3,"append":[]}"#,
        r#"{"profile":7,"after":3,"append":[],"focus":true}"#,
        r#"{"profile":7,"after":3,"append":[{"input":"x"}]}"#,
        r#"{"profile":7,"after":3,"append":[],"origin":"https://other.example"}"#,
    ] {
        assert!(Pending::new(scope(), body.as_bytes()).is_err());
    }
}
