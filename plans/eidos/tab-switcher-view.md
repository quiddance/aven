# Tab switcher preferences · QUI-624

This inactive [Settings group](../../platforms/desktop/settings-view/src/switcher.rs)
uses the three Mac menu titles as stable accessibility labels. The adjacent
text is decorative. Each menu offers the native labels in native order.

| Menu | Options | Wire field and values |
| --- | --- | --- |
| View | List, Gallery | `layout` · `list`, `gallery` |
| Number of tabs | 3, 5, 7 | `count` · 3, 5, 7 |
| Include tabs from | Current Space, All Spaces | `scope` · `currentSpace`, `allSpaces` |

## Ownership

Mount `aven_settings_view::switcher::Switcher` once per independently
supplied window and Settings session. Pass the expected positive revision
and a complete JSON object to `apply`. For example, the first frame can be

```json
{"version":1,"window":"AAAAAAAA-BBBB-CCCC-DDDD-000000000001","session":"AAAAAAAA-BBBB-CCCC-DDDD-000000000002","revision":1,"layout":"list","count":5,"scope":"allSpaces"}
```

Choosing Gallery emits the following UTF-8 bytes without a line ending.

```text
1|AAAAAAAA-BBBB-CCCC-DDDD-000000000001|AAAAAAAA-BBBB-CCCC-DDDD-000000000002|1|layout|gallery
```

The first real change disables all three menus. The owner must revalidate
the intent and supply a higher revision with its current values after either
acceptance or rejection. The view never writes preferences or selects a
fallback. A malformed or oversized frame (over 4096 bytes), wrong identity,
replayed revision or `None` clears the group and returns false. A rejected
new revision is spent. Drop the mount on a scope change and use a fresh
session for a new opening.

Eidos preserves pending edits across value-only changes. Keying the group
by owner revision retires its native menu IDs and observers together.
A shared revision gate also rejects edits queued before a batched refresh.
New menus start with the exact supplied selection and send no initial event.

## Evidence and limits

From `platforms/desktop/settings-view` with the [current component SDK](component-check.md),
run `cargo test --offline --locked --test switcher`. The [tests](../../platforms/desktop/settings-view/tests/switcher.rs)
inspect the emitted choice properties, send native extension events for
all seven options and check replay, malformed input, batched replacement,
scope retirement and callback release.

The [exchange peer](../../platforms/desktop/settings-view/examples/switcher_exchange.rs)
runs with `cargo run --offline --locked --example switcher_exchange`.
Send two LF-terminated lines for window and session, then the frame above.
Read one LF-terminated intent per frame and increment the revision after
applying each change in memory. The expected choices are Gallery, 7 and
Current Space. After the fourth frame the peer clears the group and
writes `cleared`. This headless check exercises Eidos commands and events.
Native geometry, focus, menu tracking and spoken output remain unverified.

Sources reviewed 31 December 2026 at Aven `69019f21` were
[TabSwitcherSettings](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift#L682-L714)
and [current behavior](../../docs/UI_BEHAVIOR.md#L140).
Eidos [single choice](https://github.com/quiddance/eidos/blob/7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac/docs/controls.md#single-choice),
[choice encoding](https://github.com/quiddance/eidos/blob/7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac/crates/eidos/src/controls.rs#L185-L223)
and [AppKit choice binding](https://github.com/quiddance/eidos/blob/7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac/backends/apple/NativeControls.swift#L136-L161)
supply the control contract. Shipping Settings routing and defaults are unchanged.
