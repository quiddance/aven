# Windows Settings search transfer (QUI-588)

This inactive bridge carries Windows Settings suggestions and Back availability. It adds no application route, C export, macOS header or editor. WinUI owns the text box, text changes and composition, popup, highlight, focus, dismissal, accessibility and native effects.

## Presentation lifetime

Create one DesktopSettingsSearchTransfer per opening over the same DesktopSettingsNavigation as the sidebar. The search session has its own UUID and increasing UInt64 revision. Establish the current navigation scope first. Replace that scope on profile or admission-context replacement even if capabilities are identical. Call refresh on every edit and whenever the scope, features or access change. Swift uses the query locally and retains only the issued results, scope and features. It never reads profile or provider names.

Deliver the exact bytes together with their revision. A nil result revokes the prior presentation at that revision. On failed delivery, popup dismissal without another edit or teardown call retire and clear the presentation. Reissue a closed-list frame with empty text to keep Back available. Drop both owners and pending layout work on window close. Never reuse a session after revision exhaustion.

The v1 JSON object has version, window and session (canonical uppercase UUIDs), revision, back (Boolean) and rows (ordered static labels). An empty list without the optional empty string means closed. An unmatched query has no rows and carries “No matching settings” in empty. The default initializer admits only Windows. The [on-demand owner](settings-demand.md) uses a separate Mac initializer with the same frame shape and a fresh session per invocation. No query, navigation destination, keyword, feature list or dynamic title crosses the boundary.

## Input

Capture the issuing frame with each callback. Send ASCII `1|WINDOW|SESSION|REV|ACTION` without terminator. REV is unsigned decimal without leading zeros. ACTION is `back`, `pick:N` (zero-based canonical decimal index, including highlighted Enter) or `enter` (bare Enter). The native editor handles Escape via dismiss with the originating revision and current native focus, text-presence and popup flags. No keystroke is synthesized.

Recheck live admission, host and features on dispatch. One accepted action consumes the whole binding. The original search owner maps the captured list to an effect sequence and navigation owns section history and detail precedence. Recheck canReveal before and after layout while applying a deferred heading effect. For a committed result in the same context, call DesktopSettingsTransfer.presentCurrent with the resulting scope and refresh the header against that same scope. This advances both independent presentation revisions while keeping a deferred reveal valid through layout. A stale or denied sidebar request returns no frame and retires its prior binding. For actual context changes always use DesktopSettingsTransfer.refresh, even on identical inputs. It rotates the scope, invalidating prior lists and deferred headings. On loss of admission clear both presentations.

## One-shot Windows layout completion · QUI-639

After a successful Windows pick or Enter, keep the exact heading effect
and its issuing transfer. Check `canReveal` before layout. This eligibility
query alone never authorizes a delivery. Once the pane is laid out, pass
the heading, actual pane, ordered visible static titles (including those
below the fold), fresh host, features and admission to `completeLayout`.
Only a single byte-exact UTF-8 title match in that pane qualifies. Use the
delivered zero-based index synchronously before the mounted list changes.

The issuing transfer consumes the matching request before validation and
delivery, even on failure or reentry. An obsolete heading cannot consume
a newer request. A successful empty header refresh keeps the request only
in the same committed scope with unchanged eligibility. A nonempty edit,
current dismissal, Back, explicit retirement or failed refresh cancels it.
Keep using the [Mac demand owner](settings-demand.md) for its own history,
focus and capability checks. Both paths share the exact title lookup.

Reviewed 31 December 2026 UTC at Aven `997c5d8c` against
[desktop search](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsSearch.swift),
[Mac layout completion](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsDemand.swift)
and the [Windows transfer](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsSearchTransfer.swift).
[Transfer tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSettingsSearchTransferTests.swift)
exercise same-title replacement, failed qualification, Back, editor
lifetime and nested callbacks without native layout or scrolling.

## Evidence

On 31 December 2026 the implementation used Aven 546c057d, docs/UI_BEHAVIOR.md Windows Settings header behavior, DESIGN.md and the existing DesktopSettingsSearch, DesktopSettingsNavigation and DesktopSettingsTransfer Swift sources. DesktopSettingsSearchTransferTests compares five synthetic frames in platforms/desktop/settings-view/tests/fixtures/search-v1.jsonl after substituting only the generated session. The sequence selects the second trackers result, closes the list, shows no matches, submits the first search result with Enter and goes Back. All seven focused XCTest cases passed with the DesktopSettingsSearchTransferTests filter. These focused Swift checks do not exercise native input, accessibility, visual layout or browser routing.
