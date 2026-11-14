# Aven for iPhone and iPad

Aven uses the same browser interface, app name, and bundle ID across Mac, iPhone, and iPad. This Apple platform host provides the UIKit scene and WebKit renderer for iPhone and iPad. From the repository root, `make build PLATFORM=ios-simulator` builds for both device families. `make build PLATFORM=ios` compiles the device bundle without signing. A physical device needs signing configured in Xcode.

Install XcodeGen with Homebrew if needed. Use `make build PLATFORM=macos` for the Chromium bundle. See the [root build guide](../../README.md#build-from-source) for Mac prerequisites.

Generate the project and open it in Xcode from the repository root.

```sh
xcodegen generate --spec platforms/ios/project.yml
open platforms/ios/Aven.xcodeproj
```

In Xcode, choose the **Aven** scheme and an iPhone or iPad simulator, then run the app. Install an iOS runtime in Xcode Settings under Components if the simulator list is empty. The deployment target is iOS 17. The generated project and build outputs are local.

For the navigation, private-browsing, and split-pane tests, start the loopback fixture in a separate terminal.

```sh
python3 -m http.server 8769 --bind 127.0.0.1 --directory platforms/ios/UITests/Fixtures
```

List simulator IDs with `xcrun simctl list devices available`, then use an iPhone or iPad ID in the destination below.

```sh
xcodebuild -project platforms/ios/Aven.xcodeproj -scheme Aven \
  -destination "platform=iOS Simulator,id=SIMULATOR_ID" \
  -derivedDataPath .build/ios -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
```
