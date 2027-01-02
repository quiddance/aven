//! Single-edit WinUI fixture. Compare the exact emitted bytes against the
//! shared encoder, without a second JSON intent decoder or floating-point IDs.
use aven_find_ui::FindIntent;
use aven_find_wire::Delivery;
#[cfg(target_os = "windows")]
use eidos::Bytes;

#[derive(Debug, PartialEq)]
#[repr(u32)]
enum Command {
    Reject,
    Edit,
    Previous,
    Next,
    Close,
}

fn classify(generation: u64, revision: u64, text: &str, payload: &[u8]) -> Command {
    use Command::*;
    let seed = serde_json::json!({
        "generation":generation, "query_revision":revision, "replace_query":"",
        "count":"", "previous":false, "next":false, "close":true
    });
    let Ok(seed) = serde_json::from_value(seed) else {
        return Reject;
    };
    let Ok((wire, _)) = Delivery::default().prepare(seed) else {
        return Reject;
    };
    let matches = |event| {
        let mut equal = false;
        let sent = wire.emit(event, |value| {
            equal = value.as_bytes() == payload;
            true
        });
        sent && equal
    };
    // Edit must be last. Only that event advances the encoder's revision.
    if matches(FindIntent::Close) {
        Close
    } else if matches(FindIntent::Previous) {
        Previous
    } else if matches(FindIntent::Next) {
        Next
    } else if !text.contains('\0') && matches(FindIntent::Edit(text.into())) {
        Edit
    } else {
        Reject
    }
}

// SAFETY: WinBrowser supplies borrowed non-null spans for this call only.
#[cfg(target_os = "windows")]
#[no_mangle]
unsafe extern "C" fn aven_probe_find_command(
    generation: u64,
    revision: u64,
    text: Bytes,
    payload: Bytes,
) -> Command {
    if text.data.is_null() || text.len > 1 << 20 || payload.data.is_null() || payload.len > 1 << 20
    {
        return Command::Reject;
    }
    let Ok(text) = std::str::from_utf8(std::slice::from_raw_parts(text.data, text.len)) else {
        return Command::Reject;
    };
    classify(
        generation,
        revision,
        text,
        std::slice::from_raw_parts(payload.data, payload.len),
    )
}

#[test]
fn exact_live_editor_and_scoped_commands_only() {
    use Command::*;
    let g = (1 << 55) + 1;
    let edit = br#"{"edit":"word","generation":36028797018963969,"query_revision":2}"#;
    assert_eq!(classify(g, 1, "word", edit), Edit);
    assert_eq!(classify(g - 1, 1, "word", edit), Reject);
    assert_eq!(classify(g, 2, "word", edit), Reject);
    assert_eq!(classify(g, 1, "changed", edit), Reject);
    assert_eq!(classify(g, 1, "word", &[&edit[..], b" "].concat()), Reject);
    let next = br#"{"action":"find.next","generation":1,"query_revision":2}"#;
    assert_eq!(classify(1, 2, "", next), Next);
    assert_eq!(classify(1, 1, "", next), Reject);
    assert_eq!(classify(1, 3, "", next), Reject);
    assert_eq!(
        classify(1, 2, "", br#"{"action":"find.close","generation":1}"#),
        Close
    );
}
