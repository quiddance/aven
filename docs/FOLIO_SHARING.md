# Sharing a Folio on Mac

This guide covers the [separately configured sharing build](../tools/folio-eidos/README.md#isolated-sharing-build).
The local editor works without sharing. The local preview creates links for testing on the same Mac.

## Choose who can see your work

Open a saved Folio and choose **Share Folio**. Opening the panel keeps the document private.
Sharing sends the drawing and its referenced media to the service. Viewers can follow
your edits and pointer. They can also save copies. Choose what to include before you share.

* **Invite only** starts selected. Use **Share & Copy Invite** and send the invitation privately.
  A new invitation expires after 48 hours. Your visitor can choose a nickname and request access
  without creating an account. The nickname is their choice and does not prove who they are.
  Compare the emoji or text code over a separate conversation with the person you invited.
  If the codes match, choose **Approve Viewer**. Otherwise decline the request.
* Select **Remember this browser on this Mac** during approval to reuse it for another Folio.
  Choosing that trusted browser grants access without another code. Check which browser you
  selected before sharing. Someone using the same browser profile may have the same access.
* **Anyone with the link** lets anyone who receives or forwards the link view your Folio.
  Choose **Share & Copy Link** only if that is what you want. The service can read public
  Folios. Both kinds of links are view-only.

Visible YouTube, YouTube Music, Spotify and Apple Music players can connect to those
services before a visitor presses Play. The provider can see the visitor’s network address
and which media was requested. Remove linked players before sharing if that matters.

## Change access or recover from an interruption

Open **Share Folio** again. Cancel a pending invitation or use **Remove** next to an
approved browser to revoke its access to this invite-only Folio. Removing one browser
does not withdraw a public link. **Stop Sharing** ends the link and invitations and
keeps the local document. It cannot erase copies someone already saved.

**Keep this Mac available.** If you lose it, you may lose the ability to withdraw a share.
Exporting a private document does not transfer control of a shared link.

| What you see | What to do |
| --- | --- |
| Sharing did not finish | Check the connection and choose **Retry**. If an update failed, use **Publish Changes** when available. |
| A file is missing or the upload is too large | Restore the missing file or reduce the drawing and media. Sharing allows an 8 MiB sealed drawing and 32 MiB of media in up to 64 parts. |
| Your edits and the shared copy both changed | Choose **Keep Both…** to save your version as a private Library copy before loading the shared version. If you have no local changes, use **Get Changes**. |
| The link may still work | Reconnect and choose **Retry Stop Sharing**. New edits stay on this Mac while withdrawal is pending. |

## Keyboard and VoiceOver verification

With keyboard navigation enabled, focus **Share Folio**, open it with Space and use Tab
and Shift-Tab to move through available actions. Check the selected visibility and trusted
browser before activating a share button. Escape dismisses the panel. Test with an
unlocked regular workspace, a disposable document and a second test browser.

For release verification, listen for the pending request count, visitor name, code,
approval role and selected visibility. Try the text code when emoji are difficult to
compare. Check that a long name, two pending requests and a connection failure leave
the action and its target clear. Confirm focus returns to the editor after dismissal.
These are manual checks for the packaged app. Keyboard traversal, announcements and
focus return have not been verified on that build.

## Verification basis

The 27 December 2026 review used Aven `a8771d3e`, the [share panel](../platforms/macos/Sources/AvenUI/FolioSharePanel.swift),
[shared controls](../tools/folio-eidos/src/sharing.rs), [owner behavior](UI_BEHAVIOR.md),
[sharing tests](../platforms/macos/Tests/AvenUITests/FolioSharingTests.swift) and
[recovery tests](../platforms/macos/Tests/AvenUITests/FolioOwnerRecoveryTests.swift).
The viewer check used synthetic media with provider responses replaced locally.
See the [distribution review](FOLIO_REHEARSAL.md) for remaining checks.
