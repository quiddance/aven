# Aven for iPhone and iPad

The Xcode app target supports both device families with WebKit. The macOS application continues to use the Chromium build in the repository root. All three use AvenCore.

Generate the project and open it in Xcode from the repository root.

```sh
xcodegen generate --spec platforms/ios/project.yml
open platforms/ios/Aven.xcodeproj
```

In Xcode, choose the **Aven** scheme and an iPhone or iPad simulator, then run the app. Install an iOS runtime in Xcode Settings under Components if the simulator list is empty. The deployment target is iOS 17. The generated project and build outputs are local.

For the navigation and private-browsing test, start the loopback fixture in a separate terminal.

```sh
python3 -m http.server 8769 --bind 127.0.0.1 --directory platforms/ios/UITests/Fixtures
```

List simulator IDs with `xcrun simctl list devices available`, then use an iPhone or iPad ID in the destination below.

```sh
xcodebuild -project platforms/ios/Aven.xcodeproj -scheme Aven \
  -destination "platform=iOS Simulator,id=SIMULATOR_ID" \
  -derivedDataPath .build/ios -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
```
