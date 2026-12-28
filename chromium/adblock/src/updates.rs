//! Optional process-wide update worker for builds provisioned with a signed feed.
//! The browser loads this library for its lifetime. Tests never start a real worker.
use lorica::{
    EASYLIST, EASYPRIVACY, Filter, Source,
    update::{Updater, read_limited},
};
use std::{path::PathBuf, sync::Once, thread, time::Duration};

fn verification_key(hex: &str) -> Option<[u8; 32]> {
    if hex.len() != 64 || !hex.bytes().all(|c| c.is_ascii_hexdigit()) {
        return None;
    }
    let mut key = [0; 32];
    for (i, byte) in key.iter_mut().enumerate() {
        *byte = u8::from_str_radix(&hex[2 * i..2 * i + 2], 16).ok()?;
    }
    Some(key)
}

fn catalog(optional: &str) -> Option<Vec<Source<'static>>> {
    let mut selected = vec![EASYLIST, EASYPRIVACY];
    if optional.is_empty() {
        return Some(selected);
    }
    for id in optional.split(',') {
        let source = [
            lorica::EASYLIST_GERMANY,
            lorica::FANBOY_ANNOYANCE,
            lorica::EASYLIST_COOKIE,
        ]
        .into_iter()
        .find(|s| s.id == id)?;
        if selected.contains(&source) {
            return None;
        }
        selected.push(source);
    }
    Some(selected)
}

fn fetch(url: &str) -> Result<Vec<u8>, Box<dyn std::error::Error>> {
    let config = ureq::Agent::config_builder()
        .https_only(true)
        .max_redirects(0)
        .timeout_global(Some(Duration::from_secs(45)))
        .build();
    let mut response = ureq::Agent::new_with_config(config).get(url).call()?;
    if response.status() != 200 {
        return Err("expected a complete list bundle".into());
    }
    Ok(read_limited(response.body_mut().as_reader())?)
}

fn cache_root() -> Option<PathBuf> {
    let (key, subdir) = if cfg!(target_os = "windows") {
        ("LOCALAPPDATA", "Aven/Lorica")
    } else {
        ("HOME", "Library/Caches/Aven/Lorica")
    };
    let root = PathBuf::from(std::env::var_os(key)?);
    root.is_absolute().then(|| root.join(subdir))
}

fn acquire<'a>(
    filter: &'a Filter,
    sources: &'a [Source<'a>],
    key: [u8; 32],
    cache: &std::path::Path,
    mut wait: impl FnMut(Duration),
) -> Result<Updater<'a>, lorica::Error> {
    loop {
        match Updater::open(filter, sources, key, cache) {
            Err(lorica::Error::Busy) => wait(Duration::from_secs(60)),
            result => return result,
        }
    }
}

pub(super) fn start(filter: &'static Filter) {
    static START: Once = Once::new();
    START.call_once(|| {
        let (Some(url), Some(public), Some(root)) = (
            option_env!("AVEN_LORICA_FEED"),
            option_env!("AVEN_LORICA_PUBLIC_KEY"),
            cache_root(),
        ) else {
            return;
        };
        let optional = option_env!("AVEN_LORICA_EXTRA_LISTS").unwrap_or("");
        let (Some(key), Some(sources)) = (verification_key(public), catalog(optional)) else {
            return;
        };
        if !url.starts_with("https://") {
            return;
        }
        let cache = root.join(public).join(if optional.is_empty() {
            "base"
        } else {
            optional
        });
        let result = thread::Builder::new()
            .name("lorica-lists".into())
            .spawn(move || {
                let Ok(mut worker) = acquire(filter, &sources, key, &cache, thread::sleep) else {
                    eprintln!("Lorica list refresh unavailable. Keeping bundled rules.");
                    return;
                };
                worker.run(
                    || fetch(url),
                    |delay, result| {
                        if result.is_err() {
                            eprintln!("Lorica refresh failed. Keeping active rules.");
                        }
                        thread::sleep(delay);
                        true
                    },
                );
            });
        if result.is_err() {
            eprintln!("Could not start Lorica list refresh.");
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn exact_public_key_and_catalog() {
        assert_eq!(verification_key(&"ab".repeat(32)), Some([0xab; 32]));
        assert!(verification_key(&"00".repeat(31)).is_none());
        assert!(verification_key(&"⛔".repeat(32)).is_none());
        assert_eq!(catalog("").unwrap(), [EASYLIST, EASYPRIVACY]);
        assert_eq!(
            catalog("easylist-germany,easylist-cookie").unwrap().len(),
            4
        );
        assert!(catalog("other").is_none());
        assert!(catalog("fanboy-annoyance,fanboy-annoyance").is_none());
    }
    #[test]
    fn plain_http_is_rejected() {
        assert!(fetch("http://example.invalid/").is_err());
    }
    #[test]
    fn another_process_can_release_the_cache_after_startup() {
        let make_filter = || {
            Filter::new(
                lorica::Snapshot::bundled([(
                    Source {
                        minimum: 1,
                        ..EASYLIST
                    },
                    "||sample.test^",
                )])
                .unwrap(),
            )
        };
        let first = make_filter();
        let second = make_filter();
        let sources = catalog("").unwrap();
        let key = ed25519_dalek::SigningKey::from_bytes(&[9; 32])
            .verifying_key()
            .to_bytes();
        let cache = tempfile::tempdir().unwrap();
        let mut owner = Some(Updater::open(&first, &sources, key, cache.path()).unwrap());
        let _worker = acquire(&second, &sources, key, cache.path(), |delay| {
            assert_eq!(delay, Duration::from_secs(60));
            drop(owner.take().expect("one lock retry"));
        })
        .unwrap();
        assert!(owner.is_none());
    }

    #[test]
    fn signed_extra_source_activates_without_changing_the_offline_base() {
        use ed25519_dalek::{Signer, SigningKey};
        use lorica::{
            Categories, Snapshot,
            update::{Bundle, List},
        };
        let base = Snapshot::bundled([
            (EASYLIST, include_str!("../lists/easylist.txt")),
            (EASYPRIVACY, include_str!("../lists/easyprivacy.txt")),
        ])
        .unwrap();
        let instance = Filter::new(base);
        let dir = tempfile::tempdir().unwrap();
        let sources = catalog("easylist-germany").unwrap();
        let signing = SigningKey::from_bytes(&[11; 32]);
        let mut worker = Updater::open(
            &instance,
            &sources,
            signing.verifying_key().to_bytes(),
            dir.path(),
        )
        .unwrap();
        let before = instance.current();
        let data = serde_json::to_vec(&Bundle {
            schema: 1,
            revision: 1,
            issued_at: 1000,
            lists: sources
                .iter()
                .zip([
                    include_str!("../lists/easylist.txt"),
                    include_str!("../lists/easyprivacy.txt"),
                    "||lorica-fixture.test^$script",
                ])
                .map(|(source, text)| List {
                    id: source.id.into(),
                    text: text.into(),
                })
                .collect(),
        })
        .unwrap();
        let mut wire = signing.sign(&data).to_bytes().to_vec();
        wire.extend(data);
        assert!(worker.apply(&wire, 1000).unwrap());
        let check = |snapshot: &Snapshot| {
            snapshot.check(
                "https://lorica-fixture.test/demo.js",
                "https://article.test/",
                "script",
                "GET",
                Categories::ALL,
            )
        };
        assert!(!check(&before).blocked());
        assert_eq!(super::super::mask(check(&instance.current())), 1);
        wire[0] ^= 1;
        assert!(worker.apply(&wire, 1000).is_err());
        assert_eq!(instance.current().revision(), 1);
    }
}
