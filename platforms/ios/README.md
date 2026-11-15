# Aven for iPhone and iPad

Aven uses the same browser interface, app name, and bundle ID across Mac, iPhone, and iPad. This Apple platform host provides the UIKit scene and WebKit renderer for iPhone and iPad. From the repository root, `make build PLATFORM=ios-simulator` builds for both device families. `make build PLATFORM=ios` compiles the device bundle without signing. A physical device needs signing configured in Xcode.

Install XcodeGen with Homebrew if needed. Use `make build PLATFORM=macos` for the Chromium bundle. See the [root build guide](../../README.md#build-from-source) for Mac prerequisites.

Generate the project and open it in Xcode from the repository root.

```sh
xcodegen generate --spec platforms/ios/project.yml
open platforms/ios/Aven.xcodeproj
```

In Xcode, choose the **Aven** scheme and an iPhone or iPad simulator, then run the app. Install an iOS runtime in Xcode Settings under Components if the simulator list is empty. The deployment target is iOS 17. The generated project and build outputs are local.

## Default browser signing

The mobile app declares HTTP and HTTPS in its bundle metadata. A Release build for the device SDK uses `AvenDefaultBrowser.entitlements`. To sign that build for default-browser eligibility, use a team, signing certificate and provisioning profile for `dev.aven.browser` that Apple has authorized for `com.apple.developer.web-browser`. Set these in Xcode or supply the signing settings for the archive from your release environment. Confirm that the profile and the signed app both contain the entitlement. The repository's unsigned device and simulator builds can use their usual commands. [Apple’s browser requirements](https://developer.apple.com/documentation/xcode/preparing-your-app-to-be-the-default-browser) · [Apple’s managed provisioning guide](https://developer.apple.com/help/account/reference/provisioning-with-managed-capabilities)

With an eligible signed build, the user chooses the default browser in system Settings. Current iOS and iPadOS expose the choice under Apps → Default Apps → Browser App. Confirm registration and opening web links from another app on an eligible device. Simulator URL delivery to Aven exercises its link handler. The iOS and iPadOS default selection is a separate device check. [Apple’s default apps guide](https://support.apple.com/121430)

## Simulator tests

Start the loopback fixture in a separate terminal for navigation, private browsing, split panes, workspace and compact toolbar tests.

```sh
python3 -m http.server 8769 --bind 127.0.0.1 --directory platforms/ios/UITests/Fixtures
```

The Archived Tabs form tests also need a separate fixture for counting local submissions.

```sh
python3 platforms/ios/UITests/Fixtures/archive/server.py
```

The mobile Privacy test uses a separate loopback fixture that serves only local resources.

```sh
python3 platforms/ios/UITests/Fixtures/privacy/server.py --port 8775
```

With that fixture running, `AVEN_PRIVACY_FRAME_FIXTURE_PORT=8775 swift test --filter WebKitBlockingRulesTests` also checks live frame conditions using macOS WebKit.

List simulator IDs with `xcrun simctl list devices available`, then use an iPhone or iPad ID in the destination below.

```sh
xcodebuild -project platforms/ios/Aven.xcodeproj -scheme Aven \
  -destination "platform=iOS Simulator,id=SIMULATOR_ID" \
  -derivedDataPath .build/ios -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
```

For `MobileHistoryImportUITests`, first build Aven and set `device` to the ID of a booted simulator. Install the app and put the synthetic documents in its Files-visible Documents directory before running the tests.

```sh
xcrun simctl install "$device" .build/ios/Build/Products/Debug-iphonesimulator/Aven.app &&
aven_data="$(xcrun simctl get_app_container "$device" dev.aven.browser data)" &&
python3 platforms/ios/UITests/Fixtures/history/prepare.py "$aven_data/Documents/Aven History Import Fixtures"
```

For `MobileExtensionUITests`, run the authored loopback page in another terminal, then place the fixture folders in the installed app’s Files-visible Documents directory before testing. This suite requires iOS or iPadOS 18.4 or later.

```sh
python3 -m http.server 8791 --bind 127.0.0.1 --directory platforms/ios/UITests/Fixtures
```

```sh
aven_data="$(xcrun simctl get_app_container "$device" dev.aven.browser data)" &&
mkdir -p "$aven_data/Documents" &&
cp -R platforms/ios/UITests/Fixtures/extensions/. "$aven_data/Documents/" &&
python3 platforms/ios/UITests/Fixtures/prepare-website-styles.py "$aven_data/Documents"
```

For `MobileCookieImportUITests`, put its synthetic documents in the installed app’s Files-visible directory. Run the separate loopback fixture in another terminal before starting the tests.

```sh
python3 platforms/ios/UITests/Fixtures/cookie-import/fixture.py "$aven_data/Documents/Aven Cookie Import Fixtures"
python3 platforms/ios/UITests/Fixtures/cookie-import/fixture.py --serve
```

In a Debug build the default compact drawer overlays the page. To compare the variant that shifts the full viewport, set `AVEN_COMPACT_SIDEBAR=push` in the Xcode launch environment. Use `overlay` to return to the default. The focused `BrowserTests/testOverlayDrawerPreservesTheLivePage` and `BrowserTests/testPushDrawerPreservesTheLivePage` tests attach screenshots of the same fixture and verify restored form state and history.

Use a compact simulator width to exercise the drawer and bottom controls. An iPad simulator opened at regular width instead exercises the docked sidebar.
