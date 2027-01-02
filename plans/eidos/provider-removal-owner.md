# Remove Provider confirmation · QUI-763

## Host contract

When the [Profiles pane](profile-pane-owner.md) accepts a saved provider’s
Remove action, it stages one confirmation. Use that pane’s providerRemoval
object immediately. Only the [preferences owner](../../core/Sources/AvenCoreDesktopBridge/DesktopProfilePresentation.swift)
can construct it from the accepted presentation. A provider ID on its own
cannot authorize another request.

Supply current navigation, admission and the same sources of fresh profile
and engine observations as the pane before opening and on each reply. Check
freshness on access changes while waiting. The owner compares the original
selection and generation, settings scope, workspace and access revisions,
engine state, provider capability, ordered provider IDs, exact display names
and query templates. A mismatch retires the request even before the first
frame. Closing or refreshing the pane also retires the confirmation. A retry
starts with a fresh action.

## Frame and response

[Remove Profile](profile-removal-owner.md) and Remove Provider share
[one-use confirmation handling](../../core/Sources/AvenCoreDesktopBridge/DesktopRemovalConfirmation.swift).
The provider frame carries only version 1, a new session UUID, platform
style and the saved provider’s display name. Keep the profile and provider
IDs, search address and draft data private.

Cancel discards the request. Confirm returns the original profile target
and provider identity as a typed proposal. The first reply for that session
consumes the frame even if malformed. The preview never changes saved
preferences. Any future write must recheck the original provider and access.

## Evidence

First-party review on 1 January 2027 at Aven 9fc75e96 covered
[Mac search provider settings](../../platforms/macos/Sources/AvenUI/SearchProviderSettings.swift),
[Windows Settings](../../platforms/windows/WinUI/SettingsWindow.h),
[AvenCore search providers](../../core/Sources/AvenCore/SearchProvider.swift)
and the [Profiles pane](../../core/Sources/AvenCoreDesktopBridge/DesktopProfilePane.swift).
Both clients identify the provider by name and describe removing its saved
command bar address. Windows rechecks the provider before calling its writer.
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopProviderRemovalTests.swift)
exercise synthetic name and address changes, access loss, duplicate titles,
replay and retirement. Native confirmation behavior and persistence remain
outside this preview.
