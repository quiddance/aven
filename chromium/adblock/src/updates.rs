//! One per-process worker. Restore verified data even when automatic checks are off.
//! The browser loads this library for its lifetime. Tests never start a real worker.
use lorica::{
    EASYLIST, EASYPRIVACY, Filter, Source,
    update::{INDEX_LIMIT, INTERVAL, MAX_BYTES, RETRY, Updater},
};
use std::{
    io::Read,
    path::{Path, PathBuf},
    sync::{Condvar, Mutex, Once},
    thread,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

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

fn custom_feed(url: &str, key: &str) -> bool {
    url.starts_with("https://")
        && !key.eq_ignore_ascii_case(PUBLIC)
        && verification_key(key).is_some()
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

type Failure = Box<dyn std::error::Error>;
const PUBLIC: &str = "40374591ea8c259cbb445e84fde05ca6af8d9c49379d5787a77a58f9c44fa4a6";
const INDEX: &str =
    "https://raw.githubusercontent.com/quiddance/lorica/refs/heads/list-channel/v1.bin";
const RELEASES: &str = "https://github.com/quiddance/lorica/releases/download/";
static AUTOMATIC: Mutex<bool> = Mutex::new(false);
static CHANGED: Condvar = Condvar::new();

pub(super) fn enable(value: bool) {
    let mut automatic = AUTOMATIC.lock().unwrap_or_else(|e| e.into_inner());
    if *automatic != value {
        *automatic = value;
        CHANGED.notify_one();
    }
}

fn allowed() -> Result<(), Failure> {
    if *AUTOMATIC.lock().unwrap_or_else(|e| e.into_inner()) {
        Ok(())
    } else {
        Err("automatic updates disabled".into())
    }
}

fn asset_url(location: &str) -> Result<&str, Failure> {
    if location.starts_with(
        "https://release-assets.githubusercontent.com/github-production-release-asset/",
    ) {
        Ok(location)
    } else {
        Err("unexpected release redirect".into())
    }
}

fn fetch(url: &str, limit: usize) -> Result<Vec<u8>, Failure> {
    use ureq::tls::{RootCerts, TlsConfig, TlsProvider};
    let config = ureq::Agent::config_builder()
        .tls_config(
            TlsConfig::builder()
                .provider(TlsProvider::NativeTls)
                .root_certs(RootCerts::PlatformVerifier)
                .build(),
        )
        .https_only(true)
        .max_redirects(0)
        .proxy(None)
        .timeout_global(Some(Duration::from_secs(45)))
        .build();
    let agent = ureq::Agent::new_with_config(config);
    allowed()?;
    let mut response = agent.get(url).call()?;
    if url.starts_with(RELEASES) && response.status() == 302 {
        let location = response
            .headers()
            .get("location")
            .ok_or("missing location")?
            .to_str()?;
        allowed()?;
        response = agent.get(asset_url(location)?).call()?;
    }
    if response.status() != 200 {
        return Err("expected complete response".into());
    }
    let mut data = Vec::new();
    response
        .body_mut()
        .as_reader()
        .take(limit as u64 + 1)
        .read_to_end(&mut data)?;
    if data.len() > limit {
        return Err("response too large".into());
    }
    allowed()?;
    Ok(data)
}

fn refresh(worker: &mut Updater<'_>, custom: Option<&str>) -> Result<bool, Failure> {
    let now = SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs();
    if let Some(url) = custom {
        return Ok(worker.apply(&fetch(url, MAX_BYTES)?, now)?);
    }
    let index = fetch(INDEX, INDEX_LIMIT)?;
    worker
        .refresh(&index, now, |revision| {
            fetch(
                &format!("{RELEASES}lists-v1-{revision}/lorica.bin"),
                MAX_BYTES,
            )
        })
        .map_err(|_| "signed list refresh failed".into())
}

fn remaining(cache: &Path, restored: bool) -> Duration {
    let delay = |name: &str, interval: Duration| {
        cache
            .join(name)
            .symlink_metadata()
            .ok()
            .and_then(|m| m.modified().ok())
            .and_then(|time| time.elapsed().ok())
            .map(|age| interval.saturating_sub(age))
            .unwrap_or_default()
    };
    let retry = delay("attempt", RETRY);
    if restored {
        retry.max(delay("success", INTERVAL))
    } else {
        retry
    }
}

fn mark(cache: &Path, name: &str) {
    let path = cache.join(name);
    let _ = std::fs::remove_file(&path);
    let _ = std::fs::File::create_new(path);
}

fn wait_until_due(delay: Duration) {
    let automatic = AUTOMATIC.lock().unwrap_or_else(|e| e.into_inner());
    if !*automatic {
        let _guard = CHANGED
            .wait_while(automatic, |v| !*v)
            .unwrap_or_else(|e| e.into_inner());
    } else if !delay.is_zero() {
        let _result = CHANGED
            .wait_timeout_while(automatic, delay, |v| *v)
            .unwrap_or_else(|e| e.into_inner());
    }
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
        let Some(root) = cache_root() else { return };
        let optional = option_env!("AVEN_LORICA_EXTRA_LISTS").unwrap_or("");
        let (custom, public) = match (
            option_env!("AVEN_LORICA_FEED"),
            option_env!("AVEN_LORICA_PUBLIC_KEY"),
        ) {
            (None, None) if optional.is_empty() => (None, PUBLIC),
            (Some(url), Some(public)) if custom_feed(url, public) => (Some(url), public),
            _ => return,
        };
        let (Some(key), Some(sources)) = (verification_key(public), catalog(optional)) else {
            return;
        };
        let cache = root.join(public).join(if optional.is_empty() {
            "base"
        } else {
            optional
        });
        let result = thread::Builder::new()
            .name("lorica-lists".into())
            .spawn(move || {
                let Ok(mut worker) = acquire(filter, &sources, key, &cache, thread::sleep) else {
                    eprintln!("Lorica list refresh unavailable. Keeping active rules.");
                    return;
                };
                let mut delay = remaining(&cache, filter.current().revision() != 0);
                loop {
                    wait_until_due(delay);
                    delay = remaining(&cache, filter.current().revision() != 0);
                    if allowed().is_err() || !delay.is_zero() {
                        continue;
                    }
                    mark(&cache, "attempt");
                    delay = match refresh(&mut worker, custom) {
                        Ok(_) => {
                            mark(&cache, "success");
                            INTERVAL
                        }
                        Err(_) => {
                            eprintln!("Lorica refresh failed. Keeping active rules.");
                            RETRY
                        }
                    };
                }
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
    fn redirects_are_scoped_and_updates_wait_for_host_preference() {
        assert!(allowed().is_err());
        assert!(asset_url("http://release-assets.githubusercontent.com/github-production-release-asset/example").is_err());
        assert!(
            asset_url("https://release-assets.githubusercontent.com.example.org/test").is_err()
        );
        assert!(asset_url("https://release-assets.githubusercontent.com/github-production-release-asset/example").is_ok());
        assert!(verification_key(PUBLIC).is_some());
        assert!(!custom_feed(INDEX, &PUBLIC.to_uppercase()));
        assert!(!custom_feed(INDEX, PUBLIC));
        assert!(!custom_feed("http://example.org", &"ab".repeat(32)));
        assert!(custom_feed("https://example.org", &"ab".repeat(32)));
    }

    #[test]
    fn restart_preserves_polling_and_retry_intervals() {
        let dir = tempfile::tempdir().unwrap();
        let cache = dir.path();
        assert!(remaining(cache, false).is_zero());
        mark(cache, "attempt");
        assert!(remaining(cache, false) > RETRY / 2);
        mark(cache, "success");
        assert!(remaining(cache, true) > INTERVAL / 2);
        assert!(remaining(cache, false) <= RETRY);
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
