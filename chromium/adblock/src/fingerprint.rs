#[test]
fn browser_scope_is_private_and_revocable() {
    use lorica_sdk::fingerprint::*;
    // Exercise the same C ABI as Chromium without involving a page or network.
    unsafe {
        let regular = lorica_session_open(false);
        let private = lorica_session_open(true);
        assert!(!regular.is_null() && !private.is_null());
        let bind = |owner, otr| {
            lorica_bind_graphics(
                owner,
                otr,
                b"default".as_ptr(),
                7,
                c"https://news.example.org/".as_ptr(),
                Policy {
                    requested: true,
                    site_exception: false,
                    documents_and_frames: true,
                    workers: true,
                },
            )
        };
        let doc = bind(regular, false);
        let reload = bind(regular, false);
        let isolated = bind(private, true);
        assert_ne!(isolated, 0);
        assert_eq!(bind(private, false), 0);
        assert!(lorica_same_scope(regular, doc, reload));
        assert!(!lorica_same_scope(regular, doc, isolated));
        lorica_retire_binding(regular, doc);
        assert!(!lorica_same_scope(regular, doc, reload));
        lorica_session_close(private);
        let opened = lorica_session_open(true);
        let new = bind(opened, true);
        assert_ne!(new, 0);
        assert!(!lorica_same_scope(opened, isolated, new));
        lorica_session_close(opened);
        lorica_session_close(regular);
    }
}
