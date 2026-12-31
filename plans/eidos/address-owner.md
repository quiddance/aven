# Inactive desktop address owner · QUI-577

[DesktopAddressBinding](../../core/Sources/AvenCoreDesktopBridge/DesktopAddressBinding.swift) reads regular and secondary windows through the desktop workspace and private windows through the private session. The private window’s generation identifies its lifetime. Its display preference comes from the regular settings owner. There is no active client route or change to address placement, editor, shortcuts or page actions.

Call the binding synchronously on the browser executor. Supply a fresh selected page and admission state on every read. Return nil when closing, blocked or unavailable. A valid empty selection has no page and opens the existing editor. Rotate the epoch whenever the active page, selection, setting or authorization changes, including away and back. Retire on failed presentation, loss of scope or close. Never retain a target across a transition.

The version 1 frame contains a window UUID, fresh token, display label and security hint. The label uses the shared display rule for web, local file and internal pages. Full display can expose the visible path, query and fragment by design. Credential-bearing and raw data URLs are rejected. A provisional or failed page supplies no committed document. Only a matching document identity and URL can contribute an insecure hint. Certificate interstitials and native security indicators remain host-owned. Do not log or persist frames.

Return the ASCII event `1|WINDOW|TOKEN|edit-current` with both UUIDs in canonical uppercase. A matching event consumes the token before the owner rechecks current scope, document, selection, settings and Open Location eligibility. Use the resulting edit intent immediately in the same window. Refresh after activation. No address or page handle is accepted in the event.

## Evidence

Reviewed 31 December 2026 against QUI-577 and Aven `89d73d10`. Sources include [address behavior](../../docs/UI_BEHAVIOR.md#address-bar-and-loading), [design principles](../../DESIGN.md), [shared page presentation](../../core/Sources/AvenCore/PageActions.swift), [desktop address checks](../../core/Sources/AvenCoreDesktopBridge/DesktopPageActions.swift), [command policy](../../core/Sources/AvenCore/BrowserCommands.swift), [macOS controls](../../platforms/macos/Sources/AvenUI/AddressBar.swift) and [Windows controls](../../platforms/windows/WinUI/AddressBar.h).

[Focused Swift tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopAddressBindingTests.swift) compare [six synthetic frames](../../platforms/desktop/address-view/tests/fixtures/address-v1.jsonl) after runtime UUID substitution and check private preference changes, stale events, missing selection, mismatched security and unsafe display inputs. Live browser admission, embedded UI, focus and assistive output remain unverified.
