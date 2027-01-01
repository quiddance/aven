# Empty browser search · QUI-729

On 1 January 2027 we checked Aven `2f72986d` and the Eidos
`b27be025` controls. The [Mac empty state](../../platforms/macos/Sources/AvenUI/AvenView.swift)
and [Windows empty search](../../platforms/windows/WinUI/AvenView.h)
both open New Tab. The toolbar address action edits the current address.
Keep those actions distinct even when the window has no page.

## Shared control

A [regular window](window-owner.md) with a page slot can present one
[search button](../../platforms/desktop/desktop-view/src/page.rs). Pass
`emptySearch` only when the window can start a new search. Include the
available page width after sidebar insets and a plain title. Pass the Mac
shortcut help with the title. Windows uses the full search prompt for
accessibility even when the visible text shortens to Search or disappears.
Use the [existing Windows thresholds](../../platforms/windows/WinUI/EmptySearch.h)
after subtracting the two 16 DIP margins. This preview accepts integer widths
from 33 to 65535. Omit the request outside that range.

The [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopWindowTransfer.swift)
admits unprotected regular Spaces with no selected tab or native page.
Withdraw the prompt when browsing is blocked, another surface covers the
page or a page becomes available. Rotate the toolbar selection generation on
replacement. An empty frame cannot also request Find, commands or page focus.
The view rejects an active sidebar tab or split pane even if the toolbar
omits navigation. A failed event send allows retry. A click returns the sidebar token in an `empty` event on the current window
revision. Revalidate the empty selection and resolve once to New Tab. Use
AvenCore to decide how to open commands. Publish a fresh frame even if the
action fails. On rejected delivery, [clear or close](window-frame.md).

## Evidence and remaining work

The [Swift peer](../../tools/eidos-desktop-check/main.swift) supplies
a disposable empty workspace to the [Rust peer](../../platforms/desktop/desktop-view/examples/find_exchange.rs).
Both layouts exercise three widths. Click the search button, reject a
repeat, open the shared command overlay, reject the removed control and
dismiss via the scrim. Check that withdrawing the prompt removes its action.
The [layout tests](../../platforms/desktop/desktop-view/tests/support/overlays.rs)
check vertical placement at two sizes using synthetic text measurements.
The Mac group sits at the center of the page. Windows centers its 52 DIP
button at 43% of the page height. The tests also check the Windows label
boundaries and accessible name. These checks do not launch a browser.

Keep production routes unchanged. The Mac paper plane and Windows setup
entry are outside this slice. Exact artwork, alignment, anchored editing,
keyboard focus, native accessibility, hover, motion, reduced motion and
paired captures against main still need verification. Private and
engine-free windows retain separate entry conditions.
