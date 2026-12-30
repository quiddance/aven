use aven_combined_probe::{
    aven_find_create, aven_lorica_page, aven_lorica_privacy, eidos_app_create,
};
use eidos::{
    eidos_ui_destroy, eidos_ui_identifier, eidos_ui_snapshot, eidos_ui_updates, Bytes, Commands, Ui,
};

struct Root(*mut Ui);

// Each factory transfers one live root to this thread. All borrowed data is
// consumed before another mutating call. Drop releases that root exactly once.
impl Root {
    fn new(factory: extern "C" fn() -> *mut Ui, expected: &str) -> Self {
        let app = factory();
        assert!(!app.is_null());
        let mut root = Self(app);
        unsafe {
            let id = eidos_ui_identifier(app);
            assert!(!id.data.is_null());
            assert_eq!(
                std::slice::from_raw_parts(id.data, id.len),
                expected.as_bytes()
            );
        }
        root.drain();
        root
    }

    fn drain(&mut self) {
        let mut batch = Commands::default();
        assert_eq!(unsafe { eidos_ui_updates(self.0, &mut batch) }, 1);
    }

    fn snapshot(&mut self, data: &[u8], accepted: bool) {
        let payload = Bytes {
            data: data.as_ptr(),
            len: data.len(),
        };
        assert_eq!(
            unsafe { eidos_ui_snapshot(self.0, payload) },
            i32::from(accepted)
        );
        self.drain();
    }
}

impl Drop for Root {
    fn drop(&mut self) {
        unsafe { eidos_ui_destroy(self.0) };
    }
}

#[test]
fn independent_roots_accept_only_their_own_snapshots() {
    let mut roots = [
        Root::new(eidos_app_create, "dev.aven.folio.toolbar"),
        Root::new(aven_lorica_privacy, "dev.quiddance.lorica"),
        Root::new(aven_lorica_page, "dev.quiddance.lorica"),
        Root::new(aven_find_create, "space.aven.findprobe"),
    ];
    // Both Lorica views use the same identifier. Only the page accepts site data.
    let snapshots: [&[u8]; 4] = [
        &[0; 5],
        br#"{"ads":true,"trackers":true,"exceptionCount":0}"#,
        br#"{"ads":true,"trackers":true,"exceptionCount":0,
             "site":{"host":"example.test","allowAds":false,"allowTrackers":false,
                     "blockedAds":0,"blockedTrackers":0,"canRepair":false}}"#,
        br#"{"count":"1 of 3","previous":true,"next":true,"close":true}"#,
    ];
    for (index, root) in roots.iter_mut().enumerate() {
        for (owner, bytes) in snapshots.iter().enumerate() {
            root.snapshot(bytes, index == owner);
        }
        root.snapshot(b"{", false);
    }
    // Destroy each sibling before exercising the next surviving root.
    for (mut root, bytes) in roots.into_iter().zip(snapshots) {
        root.snapshot(bytes, true);
    }
}
