# iOS build and Simulator

Flutter 3.50 supports iOS 15 and later. This tree targets 15.0
(`ios/Podfile`, `IPHONEOS_DEPLOYMENT_TARGET`). The bundle id is
`dev.chuk.chat`, the same as Android and macOS.

A Mac with Xcode is required. Linux cannot boot the iOS Simulator.

Flutter 3.50 uses Swift Package Manager by default. Three plugins still
need CocoaPods: `flutter_inappwebview_ios`, `irondash_engine_context`,
`super_native_extensions`. Keep `ios/Podfile`. If a machine cannot
resolve Swift packages, fall back with:

```bash
flutter config --no-enable-swift-package-manager
cd ios && pod install
```

CocoaPods compiles `permission_handler` out unless the `PERMISSION_*`
macros in `ios/Podfile` stay on. Those macros match the usage strings
in `ios/Runner/Info.plist`. `ios/Podfile.lock` is committed so a
CocoaPods install stays on the same plugin versions.

## Simulator

```bash
scripts/ios_simulator.sh start     # boot the first available iPhone, wait
scripts/ios_simulator.sh status
scripts/ios_simulator.sh shot _scratch/ios.png
scripts/ios_simulator.sh stop
```

`IOS_SIMULATOR_NAME` picks a device by name. `./run.sh ios-vm` boots the
simulator and then runs the debug app with the same `.env` defines as the
other targets.

## Build

```bash
flutter build ios --simulator --debug
flutter build ios --release --no-codesign
```

The unsigned release is what `.github/workflows/build-cross-platform.yml`
uploads when `build_ios` is on. Push (`GoogleService-Info.plist`) is
optional, same as Android `google-services.json`: without the file the app
runs and push stays off.

## Check

`flutter build ios --simulator --debug` must succeed on a Mac, and
`scripts/ios_simulator.sh shot` must show the launched app.
