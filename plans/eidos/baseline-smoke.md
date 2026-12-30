# Mac smoke assertion inventory

Static expansion of [smoke.py](../../tools/smoke.py) at Aven `2a8ad69e` (30 December 2026). Compare each report by set equality. Counts are expected check names per invocation, with shared PiP sets expanded. See [execution notes](baselines.md) for additional gates and the conditional cosmetic checks. No execution results.

## `default` (111)

`bridge-version`, `renderer-javascript`, `native-view-host`, `navigation`, `web-transparency`, `web-transparency-document-start`, `web-transparency-initial-background`, `web-cleanup`, `content-blocking`, `content-blocking-counts`, `native-extension-actions`, `extension-popup-click-new-tab`, `extension-permission-prompt-and-contexts`, `native-password-suggestion-setting`, `same-profile-cookies`, `profile-isolation`, `favicon`, `certificate-errors`, `native-certificate-inspection`, `swiftui-host-layout`, `native-window-visible`, `native-menu-surface`, `native-header-alignment`, `space-profile-reassignment`, `page-audio-muting`, `split-view-hosts`, `split-page-focus`, `split-three-native-tiles`, `split-four-native-tiles`, `split-tile-drag`, `split-hover-controls`, `split-tile-drag-columns`, `split-tile-drag-reorientation`, `split-shortcut-commands`, `split-sidebar-row-drops`, `split-sidebar-web-orientations`, `download-progress`, `download-pause-resume`, `download-completion`, `download-index-search`, `download-file-sync`, `protected-content-default`, `encrypted-media-playback`, `h264-aac-codecs`, `progressive-mp4-adts`, `web-audio-aac`, `webrtc-h264-vp8-opus`, `widevine-license-gate`, `internal-page-navigation`, `local-file-navigation`, `source-navigation`, `sidebar-auto-hide-layout`, `shortcut-menu-bindings`, `private-browsing-isolation`, `private-extension-consent`, `find-in-page`, `page-zoom`, `force-reload`, `developer-tools-inline`, `source-command-inline`, `remote-debugging-runtime`, `remote-debugging-approval`, `remote-debugging-protocol`, `window-translucency`, `native-load-progress`, `native-connection-security`, `sidebar-library-layout`, `sidebar-hover-corridor`, `site-settings-navigation`, `extension-manager-navigation`, `native-profile-settings`, `native-autofill-settings`, `command-history-search`, `command-history-profile-isolation`, `command-history-favicon`, `command-history-http-errors`, `command-history-after-error`, `glance-page-transfer`, `quick-view-dismissal`, `quick-view-triggers`, `quick-view-captured-escape`, `quick-view-maximize`, `quick-view-layout`, `quick-view-new-tab-link`, `web-context-menu`, `tab-incidental-audio-excluded`, `tab-incidental-pip-excluded`, `tab-audio-controls`, `tab-video-controls`, `tab-media-lifecycle`, `meeting-pip`, `meeting-pip-chat`, `meeting-pip-size-toggle`, `meeting-pip-participant-navigation`, `meeting-pip-links`, `meeting-pip-resize`, `meeting-pip-unsupported`, `meeting-pip-lock`, `pip-dismissal`, `video-pip`, `video-pip-close-pauses`, `video-pip-size-toggle`, `automatic-video-pip`, `automatic-app-video-pip`, `muted-video-pip-excluded`, `document-pip`, `pip-return-to-space`, `pip-interaction-keeps-focus`, `media-device-permission`, `media-device-denial`, `site-permission-bubble`

## `--extension-actions-only` (5)

`bridge-version`, `native-extension-actions`, `extension-popup-click-new-tab`, `extension-permission-prompt-and-contexts`, `native-password-suggestion-setting`

## `--pip-only` (19)

`bridge-version`, `meeting-pip`, `meeting-pip-chat`, `meeting-pip-size-toggle`, `meeting-pip-participant-navigation`, `meeting-pip-links`, `meeting-pip-resize`, `meeting-pip-unsupported`, `meeting-pip-lock`, `pip-dismissal`, `video-pip`, `video-pip-close-pauses`, `video-pip-size-toggle`, `automatic-video-pip`, `automatic-app-video-pip`, `muted-video-pip-excluded`, `document-pip`, `pip-return-to-space`, `pip-interaction-keeps-focus`

## `--meeting-pip-only` (10)

`bridge-version`, `meeting-pip`, `meeting-pip-chat`, `meeting-pip-size-toggle`, `meeting-pip-participant-navigation`, `meeting-pip-links`, `meeting-pip-resize`, `meeting-pip-unsupported`, `meeting-pip-lock`, `pip-dismissal`

## `--roadmap-only` (6)

`bridge-version`, `mirrored-windows`, `navigation-restore`, `reader-mode`, `native-autofill-settings`, `rapid-window-resize`

## `--tab-media-only` (6)

`bridge-version`, `tab-incidental-audio-excluded`, `tab-incidental-pip-excluded`, `tab-audio-controls`, `tab-video-controls`, `tab-media-lifecycle`

## `--renderer-stability-only` (4)

`bridge-version`, `renderer-dom-move-image-decode`, `renderer-resize-visibility`, `renderer-painted-frame`

## `--glance-focus-only` (5)

`bridge-version`, `glance-direct-activation`, `glance-external-direct-activation`, `glance-reuse-direct-activation`, `glance-dock-reopen-and-window-list`

## `--dock-only` (5)

`bridge-version`, `dock-native-window-menu`, `dock-browser-window-listed`, `dock-window-selected`, `dock-closed-window-removed`

## `--fullscreen-only` (9)

`bridge-version`, `fullscreen-element-and-script-exit`, `fullscreen-nested-frame-origin`, `fullscreen-browser-exit`, `fullscreen-video-and-escape`, `fullscreen-quit-cancel`, `fullscreen-hidden-page-exit`, `fullscreen-lock-exit`, `fullscreen-navigation-exit`

## `--tab-switch-only` (6)

`bridge-version`, `tab-switch-native-handoff`, `tab-switch-no-transition`, `space-swipe-page-before-settling`, `space-switch-native-handoff`, `drawer-back-swipe-transition`

## `--website-profiles-only` (3)

`bridge-version`, `website-profile-storage-isolation`, `website-profile-redirect-before-request`

## `--folio-only` (11)

`bridge-version`, `folio-command-split`, `folio-split-header`, `folio-viewport-cache`, `folio-image-cache`, `folio-drop-destination`, `folio-paste-preview`, `folio-provider-parity`, `folio-image-paste`, `folio-inline-layout`, `folio-rich-text`

## `--pdf-only` (7)

`bridge-version`, `pdf-inline`, `pdf-binary`, `pdf-attachment`, `pdf-downloads`, `pdf-preview`, `pdf-exit`

## `--cosmetic-only` (7)

`bridge-version`, `aven-local-headless-cosmetic-v1`, `cosmetic-policy`, `cosmetic-navigation`, `cosmetic-counts`, `cosmetic-repairs`, `cosmetic-repair-boundaries`

## `--full-page-only` (4)

`bridge-version`, `aven-local-headless-full-page-v1`, `full-page-retry`, `full-page-pixels`

## `--glance-colors-only` (2)

`bridge-version`, `glance-renderer-colors`

## `--arc-import-only` (6)

`bridge-version`, `arc-password-anonymous-descriptor`, `arc-password-conflicts-kept`, `arc-password-profile-isolation`, `arc-cookie-profile-isolation`, `live-folder-native-feed-refresh`

## `--module-settings-only` (6)

`bridge-version`, `module-settings-mount`, `module-settings-resize-theme`, `module-settings-navigation`, `module-settings-remount-close`, `aven-local-headless-modules-v1`

## `--history-only` (16)

`bridge-version`, `network-request-cleanup`, `encrypted-media-playback`, `h264-aac-codecs`, `progressive-mp4-adts`, `web-audio-aac`, `webrtc-h264-vp8-opus`, `widevine-license-gate`, `command-history-search`, `command-history-profile-isolation`, `command-history-favicon`, `command-history-http-errors`, `command-history-after-error`, `tab-opener-target-blank`, `tab-opener-command-click`, `tab-opener-background-toast`

## `--quick-view-hover-only` (6)

`bridge-version`, `quick-view-hover-trigger`, `quick-view-preview-fills-card`, `quick-view-hover-profile-isolation`, `quick-view-expand-live-page`, `quick-view-style-isolation`

## `--developer-mode-only` (8)

`bridge-version`, `developer-toolbar`, `developer-screenshot`, `developer-region-interaction`, `developer-tools`, `developer-pane-isolation`, `developer-pane-toolbar-layout`, `site-permission-bubble`

## `--protected-page-only` (5)

`bridge-version`, `protected-page-hidden`, `protected-page-muted`, `protected-page-capture-denied`, `protected-page-resumed`

## `--media-panel-only` (7)

`bridge-version`, `media-live-page`, `media-page-resize`, `media-text-insertion`, `media-file-discovery`, `media-preview-dismissal`, `media-clipboard-preserved`

## `--private-storage-only` (12)

`bridge-version`, `private-profile-encrypted`, `private-export-excluded`, `private-manual-lock-sealed`, `private-password-remount`, `private-protection-removal`, `private-removal-fresh-auth`, `private-in-place-password-change`, `private-recovery-key-reset`, `private-relocated-backup-recovery`, `private-wrong-kit-retry`, `private-hardware-rebind-recovery`

## `--error-page-only` (5)

`bridge-version`, `custom-network-error`, `error-page-reload`, `custom-dns-error`, `security-error-preserved`

## `--private-storage-interactive` (6)

`bridge-version`, `private-device-enrollment`, `private-device-password-replacement`, `private-device-password-fallback`, `private-mac-lock-sleep`, `private-device-restore-organization`
