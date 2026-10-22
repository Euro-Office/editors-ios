# editors-ios

Native document, spreadsheet, presentation and PDF editors for the Euro-Office iOS app. Not started yet: this repository holds the iOS-specific parts once work on them begins.

The editors share their engine with the Android app: [editors-engine](https://github.com/Euro-Office/editors-engine) runs current sdkjs in core's doctrenderer and draws pages with core's graphics engine. This repository will hold what is iOS's own:

- the engine's binding (Objective-C++ or Swift's C++ interoperability), which adds its sources to editors-engine's `eoengine` CMake target, as editors-android's JNI binding does;
- the editor UI (Swift);
- iOS resources and translations.

Both are submodules of [MobileEditors](https://github.com/Euro-Office/MobileEditors), which pins editors-engine, core and sdkjs.

## Open questions

- **core for iOS:** core has to be built for iOS (arm64 devices and simulators), like `core-android` for Android.
- **JavaScript engine:** iOS doesn't allow V8's JIT in apps; core's doctrenderer can use JavaScriptCore instead, which editors-engine has to be checked with.
- **App shell:** which iOS app hosts the editors (file manager, accounts, Nextcloud).
