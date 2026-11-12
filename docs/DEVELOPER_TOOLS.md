# Aven developer tools

## Requirements and implementation provenance — 9 November 2026

The owner requested inline DevTools and View Source within the current Aven window's web area, with the sidebar retained, and a way to enable Chrome DevTools Protocol while Aven is already running. This task uses Aven's own sources, the pinned official Chromium source `6449d9f9a6a906edff724b7b220199b3fde4615c` (158.0.8127.18), public Apple platform APIs and the official documentation linked below. No proprietary third-party application, binary-analysis output or proprietary implementation material was consulted.

Chromium's DevToolsWindow normally docks through BrowserWindowInterface, which Aven's native page host does not use. Aven adds narrow macOS integration hooks: managed pages permit docking, the existing inspector frontend is hosted alongside the inspected content in a native view confined to the web area, and Chromium's own DevToolsContentsResizingStrategy computes the viewport. The frontend, console, element picker, docking controls, protocol bindings, policy checks and before-unload handling remain Chromium's. Stored undocked preferences default back to an inline dock when opening tools on an Aven page. Explicit frontend undocking remains available. Aven's source-view action uses RenderFrameHost.ViewSource so Chromium can retain cached-response and frame-navigation information; restored source contents are adopted into an Aven tab and loaded through the existing navigation controller.

Chromium already supports runtime remote debugging through the `DevToolsRemoteDebuggingEnabled` preference when its `DevToolsAcceptDebuggingConnections` feature is enabled, as it is by default on this pinned macOS build. Advanced Settings exposes that existing switch and the direct browser WebSocket endpoint. Aven starts each session with the user-controlled switch disabled, retains policy and launch-option restrictions, and uses Chromium's existing loopback socket factory and origin checks. Each connection uses Chromium's approval mode, with an Aven-native Deny/Allow prompt replacing its BrowserWindow-dependent dialog. Deny is the default; requests are rejected if no native window is available, another sheet is open, or debugging was disabled before approval. Disabling the switch stops the server and its connections. Aven-managed WebContents are reported as page targets so standard CDP target discovery can find them.

In approval mode Chromium intentionally disables HTTP discovery endpoints, including `/json/version` and `/json/list`. Clients must use the displayed `ws://HOST:PORT/devtools/browser` endpoint directly and handle the approval prompt; this avoids adding an unauthenticated target-list endpoint. A connected debugger can inspect and control signed-in browsing sessions, which the settings and approval prompt explain. Aven does not add an unrestricted unauthenticated mode or allow arbitrary WebSocket origins.

Implementation: bridge ABI 22, `chromium/embedder/aven_engine.h` and `.mm`, scoped hooks in `chromium/patches/native-ui.patch`, AvenStore's source action, and `Sources/AvenUI/DebuggingSettings.swift` inside Advanced Settings.

## Using the features

- **Developer Tools:** use View → Developer → Developer Tools, or the default ⌥⌘I shortcut. The shortcut opens and closes DevTools, including while the inspector has keyboard focus. The JavaScript Console and Inspect Elements commands use the same inline frontend.
- **View Page Source:** use the default ⌥⌘U shortcut. The source opens as another Aven tab in the same window; the original tab and its inspector are retained.
- **Remote debugging:** enable **Allow remote debugging connections** in Settings → Advanced, copy the displayed WebSocket endpoint, and give that endpoint to a CDP client. Approve the connection in Aven. Turn the setting off to disconnect clients and stop listening. Relaunching Aven resets this user-controlled opt-in.

The copied endpoint is for direct WebSocket connections. Clients that require HTTP `/json` discovery need support for Chromium's approval workflow or direct-endpoint configuration. Compatibility with particular third-party debugging clients has not been established by the protocol tests.

## Exit shortcuts

Settings → Shortcuts lets users change, disable, or reset the **Developer Tools** binding and the named tab, window, sidebar, split, and full-screen shortcuts. Aven dispatches those commands from the window before the inspector handles the event.

**Dismiss Active Feature** defaults to Escape and applies to Command Bar, Find, Library sections, the recent-tab switcher, Quick View, and Glance address editing. It dismisses one layer at a time. If a Quick View page captures Escape, the next press dismisses the preview. A custom dismissal chord goes directly to Aven. **Close Highlighted Tab in Switcher** defaults to Control-W. Dialogs, inline text editing, drag cancellation, and the shortcut recorder follow their own cancellation conventions.

This behavior follows the owner's shortcut report on 9 November 2026 and Aven's existing menu, shortcut settings, and page and window event handlers. The implementation uses the existing AppKit local event monitors and Aven's shortcut catalog. No proprietary third-party implementation material was used.

The shortcut update passed 143 app tests and all 78 browser checks. The browser fixture exercised both the default and a remapped DevTools binding with inspector focus, and the remapped dismissal across the main panels and Quick View. In the regular app, the default DevTools chord opened and closed the inspector, Escape dismissed Command Bar, Find, and Library, and Settings entered and cancelled shortcut recording.

## Verification

On 9 November 2026, the required engine verification passed 141 app tests, 33 tooling tests, and all 78 browser checks on both the signed build and its saved copy. The browser checks cover same-window docking and resizing, a same-window source tab, return to the original inspector, per-connection denial and approval, page discovery and JavaScript evaluation over CDP, and disconnect and restart through the runtime switch. The existing sidebar, preview, media, and picture-in-picture checks also passed. In the restored development app, the inspector was visible docked on the right with the sidebar present, its Close control worked, and the Advanced Settings debugging switch was off. Formatting checks passed for the changed files. Scoped lint reported existing findings in older test and tool code, which were left unchanged.

## Permitted sources

Consulted on 9 November 2026:

- [Chrome's runtime remote-debugging and approval flow](https://developer.chrome.com/blog/chrome-devtools-mcp-debug-your-browser-session): runtime opt-in, per-connection approval and debugger access to the current session. Aven does not integrate the article's agent or AI features.
- [Chrome DevTools Protocol](https://chromedevtools.github.io/devtools-protocol/): standard browser/target protocol transport and commands.
- [DevToolsWindow](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/chrome/browser/devtools/devtools_window.cc), `devtools_window_views.cc` and `devtools_contents_resizing_strategy.cc`: frontend ownership, docking, viewport bounds, activation and close lifecycle.
- [RemoteDebuggingServer](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/chrome/browser/devtools/remote_debugging_server.cc), `chrome_devtools_manager_delegate.cc`, `devtools_connection_dialog.cc`, and `content/browser/devtools/devtools_http_handler.cc`: runtime preferences, loopback binding, approval, stop behavior and HTTP discovery restrictions.
- [WebContentsImpl source-view behavior](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/content/browser/web_contents/web_contents_impl.cc) and public `RenderFrameHost.ViewSource`: cached-response source navigation and adopting restored contents.
