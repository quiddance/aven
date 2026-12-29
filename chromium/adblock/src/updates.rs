//! One per-process worker. Restore verified data even when automatic checks are off.
//! The browser loads this library for its lifetime. Tests never start a real worker.
use crate::packs;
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
#[derive(Clone, Copy, Default)]
struct Checks {
    selection_changed: bool,
    automatic: bool,
    ready: bool,
    requested: bool,
    running: bool,
    manual: bool,
    failed: bool,
    last_success: u64,
    next_attempt: u64,
}

impl Checks {
    fn request(&mut self) -> bool {
        if !self.ready || self.running || self.requested {
            return false;
        }
        self.requested = true;
        true
    }

    fn begin(&mut self, due: bool) -> bool {
        // A newer selection arrived while opening caches. Keep the manual
        // request queued until the worker prepares the current source set.
        if self.selection_changed || self.running || !(self.requested || self.automatic && due) {
            return false;
        }
        self.running = true;
        self.manual = std::mem::take(&mut self.requested);
        true
    }

    fn allowed(&self) -> bool {
        self.automatic || (self.running && self.manual)
    }

    fn complete(&mut self, success: bool, now: u64, delay: Duration) {
        self.manual = false;
        self.running = false;
        self.failed = !success;
        if success {
            self.last_success = now;
        }
        self.next_attempt = now.saturating_add(delay.as_secs());
    }
}

static CHECKS: std::sync::LazyLock<Mutex<Checks>> = std::sync::LazyLock::new(Mutex::default);
static CHANGED: Condvar = Condvar::new();

fn checks() -> std::sync::MutexGuard<'static, Checks> {
    CHECKS.lock().unwrap_or_else(|e| e.into_inner())
}

pub(super) fn selection_changed() {
    checks().selection_changed = true;
    CHANGED.notify_one();
}

pub(super) fn enable(value: bool) {
    let mut state = checks();
    if state.automatic != value {
        state.automatic = value;
        CHANGED.notify_one();
    }
}

pub(super) fn request() -> bool {
    let accepted = checks().request();
    if accepted {
        CHANGED.notify_one();
    }
    accepted
}

// Bits shared with the native status presentation. Packaged revision 0
// always uses only the two built-in lists.
fn extra_lists(optional: &str) -> u64 {
    optional.split(',').fold(0, |mask, id| {
        mask | match id {
            "easylist-germany" => 1,
            "easylist-cookie" => 2,
            "fanboy-annoyance" => 4,
            _ => 0,
        }
    })
}

pub(super) fn status() -> super::ListStatus {
    let s = *checks();
    super::ListStatus {
        extra_lists: extra_lists(option_env!("AVEN_LORICA_EXTRA_LISTS").unwrap_or("")),
        ready: s.ready.into(),
        automatic: s.automatic.into(),
        checking: (s.requested || s.running).into(),
        failed: s.failed.into(),
        last_success: s.last_success,
        next_attempt: if s.automatic && !(s.requested || s.running) {
            s.next_attempt
        } else {
            0
        },
    }
}

fn allowed(channel: Option<u8>) -> Result<(), Failure> {
    if channel.is_some_and(|bit| packs::selected() & bit == 0) {
        return Err("list deselected".into());
    }
    if checks().allowed() {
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

fn fetch(url: &str, limit: usize, channel: Option<u8>) -> Result<Vec<u8>, Failure> {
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
    allowed(channel)?;
    let mut response = agent.get(url).call()?;
    if url.starts_with(RELEASES) && response.status() == 302 {
        let location = response
            .headers()
            .get("location")
            .ok_or("missing location")?
            .to_str()?;
        allowed(channel)?;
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
    allowed(channel)?;
    Ok(data)
}

fn refresh(
    worker: &mut Updater<'_>,
    custom: Option<&str>,
    channel: Option<(&str, u8)>,
) -> Result<bool, Failure> {
    let now = SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs();
    if let Some(url) = custom {
        return Ok(worker.apply(&fetch(url, MAX_BYTES, None)?, now)?);
    }
    let (index_url, prefix) = match channel {
        Some((id, _)) => (INDEX.replace("list-channel", &format!("list-{id}")), id),
        None => (INDEX.to_owned(), "lists"),
    };
    let bit = channel.map(|(_, bit)| bit);
    let index = fetch(&index_url, INDEX_LIMIT, bit)?;
    worker
        .refresh(&index, now, |revision| {
            fetch(
                &format!("{RELEASES}{prefix}-v1-{revision}/lorica.bin"),
                MAX_BYTES,
                bit,
            )
        })
        .map_err(|_| "signed list refresh failed".into())
}

fn remaining(cache: &Path, restored: bool) -> Duration {
    let modified = |name: &str| cache.join(name).symlink_metadata().ok()?.modified().ok();
    let attempt = modified("attempt");
    // A failed manual check can be newer than a still-current verified
    // snapshot. Its retry must supersede the older six-hour deadline.
    let (last, interval) = match modified("success") {
        Some(success) if restored && attempt.is_none_or(|time| time <= success) => {
            (Some(success), INTERVAL)
        }
        _ => (attempt, RETRY),
    };
    last.and_then(|time| time.elapsed().ok())
        .map(|age| interval.saturating_sub(age))
        .unwrap_or_default()
}

// The process starts with an empty mask even when restoring preferences.
// Remember failed sources separately so reopening or removing a different
// list cannot turn a pending retry into an immediate automatic download.
fn missing_deadline(cache: &Path, id: &str, now: SystemTime) -> SystemTime {
    cache
        .join(id)
        .symlink_metadata()
        .ok()
        .and_then(|metadata| metadata.modified().ok())
        .filter(|time| *time <= now)
        .and_then(|time| time.checked_add(RETRY))
        .unwrap_or(now)
}

fn mark(cache: &Path, name: &str) {
    let path = cache.join(name);
    let _ = std::fs::remove_file(&path);
    let _ = std::fs::File::create_new(path);
}

fn timestamp(time: SystemTime) -> u64 {
    time.duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

fn wait_until_due(delay: Duration) {
    let guard = checks();
    if !guard.automatic {
        let _guard = CHANGED
            .wait_while(guard, |s| {
                !s.automatic && !s.requested && !s.selection_changed
            })
            .unwrap_or_else(|e| e.into_inner());
    } else if !delay.is_zero() {
        let _result = CHANGED
            .wait_timeout_while(guard, delay, |s| {
                s.automatic && !s.requested && !s.selection_changed
            })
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
                // Each channel owns a separate updater, revision and writer lease.
                // Load an opted-in cache even when automatic downloads are off.
                let catalog = packs::CHANNELS.map(|(pack, _)| [pack.source()]);
                let mut optional: [Option<Updater<'_>>; packs::CHANNELS.len()] =
                    std::array::from_fn(|_| None);
                let mut delay = remaining(&cache, filter.current().revision() != 0);
                let last_success = cache
                    .join("success")
                    .symlink_metadata()
                    .ok()
                    .and_then(|m| m.modified().ok())
                    .map(timestamp)
                    .unwrap_or_default();
                {
                    let mut state = checks();
                    state.ready = true;
                    state.last_success = last_success;
                    state.next_attempt =
                        timestamp(SystemTime::now()).saturating_add(delay.as_secs());
                }
                let mut deadline = SystemTime::now() + delay;
                loop {
                    wait_until_due(
                        deadline
                            .duration_since(SystemTime::now())
                            .unwrap_or_default(),
                    );
                    let changed = std::mem::take(&mut checks().selection_changed);
                    let selected = packs::selected();
                    let mut next = deadline;
                    for (index, (pack, bit)) in packs::CHANNELS.into_iter().enumerate() {
                        if selected & bit == 0 {
                            optional[index] = None;
                            continue;
                        }
                        if optional[index].is_none() {
                            let input = packs::filter(index);
                            let path = root.join(public).join("optional").join(pack.source().id);
                            optional[index] =
                                Updater::open(input, &catalog[index], key, &path).ok();
                            if input.current().revision() != 0 {
                                packs::changed();
                            }
                        }
                        if changed
                            && (packs::filter(index).current().revision() == 0
                                || optional[index].is_none())
                        {
                            next = next.min(missing_deadline(
                                &cache,
                                pack.source().id,
                                SystemTime::now(),
                            ));
                        }
                    }
                    {
                        let mut state = checks();
                        if state.selection_changed {
                            continue;
                        }
                        deadline = next;
                        state.next_attempt = timestamp(deadline);
                        if !state.begin(SystemTime::now() >= deadline) {
                            continue;
                        }
                    }
                    mark(&cache, "attempt");
                    let base = refresh(&mut worker, custom, None);
                    if matches!(base, Ok(true)) {
                        packs::changed();
                    }
                    let mut success = base.is_ok();
                    for (index, (pack, bit)) in packs::CHANNELS.into_iter().enumerate() {
                        if selected & packs::selected() & bit == 0 {
                            continue;
                        }
                        let refreshed = optional[index]
                            .as_mut()
                            .map(|updater| refresh(updater, None, Some((pack.source().id, bit))));
                        match refreshed {
                            Some(Ok(installed)) => {
                                let _ = std::fs::remove_file(cache.join(pack.source().id));
                                if installed {
                                    packs::changed();
                                }
                            }
                            _ if packs::selected() & bit != 0 => {
                                mark(&cache, pack.source().id);
                                success = false;
                            }
                            _ => {}
                        }
                    }
                    if success {
                        mark(&cache, "success");
                        delay = INTERVAL;
                    } else {
                        eprintln!("Lorica refresh failed. Keeping active rules.");
                        mark(&cache, "attempt");
                        delay = RETRY;
                    }
                    let now = SystemTime::now();
                    deadline = now + delay;
                    checks().complete(success, timestamp(now), delay);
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
    fn manual_check_is_single_flight_and_does_not_change_preferences() {
        let mut s = Checks::default();
        assert!(!s.request());
        s.ready = true;
        assert!(!s.begin(true));
        assert!(s.request());
        assert!(!s.request());
        assert!(s.begin(false) && s.allowed());
        assert!(!s.request());
        s.complete(true, 100, INTERVAL);
        assert!(!s.allowed() && !s.automatic);
        assert_eq!(s.last_success, 100);
        assert_eq!(s.next_attempt, 100 + INTERVAL.as_secs());
        s.automatic = true;
        assert!(!s.begin(false));
        assert!(s.begin(true) && s.allowed());
        s.automatic = false;
        assert!(!s.allowed());
        s.complete(false, 200, RETRY);
        assert_eq!(s.last_success, 100);
        assert!(s.failed && !s.running);
        assert!(s.request());
    }

    #[test]
    fn manual_request_waits_for_selection_during_restore() {
        let mut state = Checks {
            ready: true,
            selection_changed: true,
            ..Default::default()
        };
        assert!(state.request());
        assert!(!state.begin(true));
        assert!(state.requested && !state.running);
        state.selection_changed = false;
        assert!(state.begin(false));
        assert!(state.manual && !state.requested);
    }

    #[test]
    fn restored_missing_pack_respects_retry_without_delaying_new_sources() {
        let dir = tempfile::tempdir().unwrap();
        let cache = dir.path();
        let [(old, _), (new, _), ..] = packs::CHANNELS;
        mark(cache, old.source().id);
        mark(cache, "attempt");
        let now = SystemTime::now();
        let restart = now + remaining(cache, true);
        let retry = missing_deadline(cache, old.source().id, now);
        assert!(restart.min(retry) > now + RETRY / 2);
        assert_eq!(missing_deadline(cache, new.source().id, now), now);
        assert!(missing_deadline(cache, old.source().id, now + RETRY) <= now + RETRY);
    }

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
        assert!(allowed(None).is_err());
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
    fn failed_manual_check_supersedes_recent_success_after_restart() {
        let dir = tempfile::tempdir().unwrap();
        let cache = dir.path();
        let success = std::fs::File::create(cache.join("success")).unwrap();
        success
            .set_modified(SystemTime::now() - Duration::from_secs(300))
            .unwrap();
        assert!(remaining(cache, true) > RETRY);
        mark(cache, "attempt");
        let delay = remaining(cache, true);
        assert!(delay > RETRY / 2 && delay <= RETRY);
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
        assert_eq!(extra_lists("easylist-germany,fanboy-annoyance"), 5);
        assert_eq!(extra_lists("easylist-cookie"), 2);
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
