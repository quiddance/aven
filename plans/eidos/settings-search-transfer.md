# Windows Settings search transfer (QUI-588)

This inactive bridge carries Windows Settings suggestions and Back availability. It adds no application route, C export, macOS header or editor. WinUI owns the text box, text changes and composition, popup, highlight, focus, dismissal, accessibility and native effects.

## Presentation lifetime

Create one DesktopSettingsSearchTransfer per opening over the same DesktopSettingsNavigation as the sidebar. The search session has its own UUID and increasing UInt64 revision. Establish the current navigation scope first. Replace that scope on profile or admission-context replacement even if capabilities are identical. Call refresh on every edit and whenever the scope, features or access change. Swift uses the query locally and retains only the issued results, scope and features. It never reads profile or provider names.

Deliver the exact bytes together with their revision. A nil result revokes the prior presentation at that revision. On failed delivery, popup dismissal without another edit or teardown call retire and clear the presentation. Reissue a closed-list frame with empty text to keep Back available. Drop both owners and pending layout work on window close. Never reuse a session after revision exhaustion.

The v1 JSON object has version, window and session (canonical uppercase UUIDs), revision, back (Boolean) and rows (ordered static labels). An empty list without the optional empty string means closed. An unmatched query has no rows and carries “No matching settings” in empty. Only admitted Windows frames are emitted. No query, navigation destination, keyword, feature list or dynamic title crosses the boundary.

## Input

Capture the issuing frame with each callback. Send ASCII `1|WINDOW|SESSION|REV|ACTION` without terminator. REV is unsigned decimal without leading zeros. ACTION is `back`, `pick:N` (zero-based canonical decimal index, including highlighted Enter) or `enter` (bare Enter). The native editor handles Escape via dismiss with the originating revision and current native focus, text-presence and popup flags. No keystroke is synthesized.

Recheck live admission, host and features on dispatch. One accepted action consumes the whole binding. The original search owner maps the captured list to an effect sequence and navigation owns section history and detail precedence. Recheck canReveal before and after layout while applying a deferred heading effect. Reissue presentation after applying effects. Search-only refresh preserves the scope and heading validity. DesktopSettingsTransfer.refresh currently rotates the sidebar scope even on equal inputs, invalidating prior lists and deferred headings. Finish the reveal before that refresh or provide a same-scope sidebar projection before connecting a live client. Always discard the reveal on genuine context replacement.

## Evidence

On 31 December 2026 the implementation used Aven 546c057d, docs/UI_BEHAVIOR.md Windows Settings header behavior, DESIGN.md and the existing DesktopSettingsSearch, DesktopSettingsNavigation and DesktopSettingsTransfer Swift sources. DesktopSettingsSearchTransferTests compares five synthetic frames in platforms/desktop/settings-view/tests/fixtures/search-v1.jsonl after substituting only the generated session. The sequence selects the second trackers result, closes the list, shows no matches, submits the first search result with Enter and goes Back. All six focused XCTest cases passed with the DesktopSettingsSearchTransferTests filter. These focused Swift checks do not exercise native input, accessibility, visual layout or browser routing.
