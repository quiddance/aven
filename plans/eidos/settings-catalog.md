# On-demand Mac Settings catalog · QUI-603

The inactive [desktop search owner](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsSearch.swift) uses one matcher for both hosts. It searches static pane titles first, then pane-qualified headings in native order. All tokens must match. Label prefixes come first. Windows retains its existing aliases, capability gates and title spelling. Mac indexes static titles. For the renamed Aven Armour group both layouts retain “content blocking”, “site protection” and “armor” as search terms. Only the visible title can be a scroll destination. A result selects the pane and, for a group, requests a reveal of its exact visible heading after layout. No setting is changed. This slice adds no editor, shortcut or application route.

## Mac host inputs

Use the existing navigation snapshot. A locked profile yields no list. Only an admitted Account row contributes the literal **Account**. Neither its provider title nor any user, profile, site, service, shortcut, diagnostic or extension data supplies searchable text. Dynamic Essentials requires the originating browser source even when another pane is selected.

Pass capabilities for the actual destination. Omit a gated heading if the host cannot establish its availability.

- Profiles and Passwords & Autofill each select a profile independently. Supply `macProfiles` and `macAutofill` only for accessible selections. Streaming playback additionally requires `macStreaming` from the streaming configuration gate. Profile and Saved details additionally require `macMultipleProfiles` and `macSavedDetails` respectively.
- Privacy includes Space VPN. Supply `macDiagnostics` when the diagnostics owner exists. Use `blocking` for the legacy inline Aven Armour and Site exceptions groups. With Lorica use only `macSiteProtection` or `macSiteExceptions` for the visible group.
- In Live Folders supply `macLiveFolderUpdates` for an unlocked selected Space. In Dynamic Essentials supply `macPreviews` for an unlocked selection and additionally `macServices` when previews are enabled.
- Quick View contains hover settings. Link routing contains launchers for Traffic Control and Website Profiles. The Mac results use the real parent headings. Nested sheets, per-service rows and provider-defined modules supply no anchors.

Refresh the scope on context replacement even when the flags look unchanged. Reissue results on availability changes. Recheck admission, scope and flags on selection and before and after layout. Only reveal a visible matching title in the current pane. This catalog cannot verify native scrolling or focus.

## Basis and checks

On 31 December 2026, checked the on-demand requirement and [Settings behavior](../../docs/UI_BEHAVIOR.md) against Aven `620955cc`. Pane order, availability and titles come from [SettingsPresentation](../../core/Sources/AvenCore/SettingsPresentation.swift), [DesktopSettingsNavigation](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsNavigation.swift) and [SettingsWindow](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift). Static groups and gates follow the [Mac UI sources](../../platforms/macos/Sources/AvenUI) for ContentBlockingSettings, VPNSettings, DiagnosticsSettings, ProfileSettings, SearchProviderSettings, StreamingSettings, AutofillSettings, ProfileVaultViews, LiveFolderSettings, DynamicEssentialSettings and DebuggingSettings.

[Synthetic tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSettingsCatalogTests.swift) exercise the shared matcher, native title differences, gated headings, private titles, missing source, lock, stale choices and deferred reveals. No browser session or profile is required.

On the local Apple Silicon host the filtered DesktopSettingsCatalogTests, DesktopSettingsSearchTests, DesktopSettingsSearchTransferTests and DesktopSettingsNavigationTests ran 27 XCTest cases with zero failures. Scoped Swift lint and format checks passed.

## Tab switcher destination · QUI-637

Mac on-demand search continues to index the static **Tab switcher** heading
in General. Windows may supply `DesktopSettingsSearch.Feature.tabSwitcher`
only when its General pane can display the [switcher controls](tab-switcher-settings.md).
The current Windows UI has no such group and leaves the capability absent.
Neither the Startup capability nor a preference value enables the result.

Both catalogs use the same title and token matcher. The conditional Windows
entry follows Sidebar and address bar, with no new aliases. Search exposes
the heading only. Selecting a result neither changes a preference nor adds
the menu options to the catalog. On loss of eligibility, refresh the scope,
retire pending controls and regenerate results. Recheck the live scope and
features before and after layout. Back returns to the prior pane and expires
any pending change addressed to the General presentation.

Reviewed 31 December 2026 UTC against Aven `3c6382cb`, the
[Mac heading](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift#L686)
and the [inactive preference owner](../../core/Sources/AvenCoreDesktopBridge/DesktopTabSwitcherSettings.swift).
The [Windows search tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSettingsSearchTests.swift)
check the capability boundary and stale reveals. The [Mac demand tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSettingsDemandTests.swift)
and [preference tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopTabSwitcherSettingsTests.swift)
start in Links, visit General, go Back and reject the pending edit against
the live-value Mac owner or disposable Windows workspace. No native search
route or setting changed.
