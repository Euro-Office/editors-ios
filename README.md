# editors-ios

Native document, spreadsheet, presentation and PDF editors for the Euro-Office iOS app. Not started yet: this repository holds the iOS-specific parts once work on them begins.

The editors share their engine with the Android app: [editors-engine](https://github.com/Euro-Office/editors-engine) runs current sdkjs in core's doctrenderer and draws pages with core's graphics engine. This repository will hold what is iOS's own:

- the engine's binding (Objective-C++ or Swift's C++ interoperability), which adds its sources to editors-engine's `eoengine` CMake target, as editors-android's JNI binding does;
- the editor UI (Swift);
- iOS resources and translations.

Both are submodules of [MobileEditors](https://github.com/Euro-Office/MobileEditors), which pins editors-engine, core and sdkjs.

## Engine

`Engine/` holds the engine's Objective-C++ binding (`EOEngine.h`, usable from Swift) and the Swift package `EditorsEngine`, which connects `EditorSession` to it. `Engine/build.sh` builds editors-engine with the binding into `Engine/build/EOEngine.xcframework`, one slice per platform whose core libraries are given:

```sh
EDITORS_ENGINE_DIR=../editors-engine CORE_SOURCE_DIR=../core CORE_LIBS_MAC=<core for macOS> Engine/build.sh
cd Engine && EO_RUNTIME_DIR=<runtime> swift test
```

The runtime directory holds core's libraries, x2t, `DoctRenderer.config`, sdkjs and the fonts. On macOS the framework finds core's libraries at `CORE_LIBS_MAC` (its rpath); an app embeds them instead.

## Open questions

- **core for iOS:** core has to be built for iOS (arm64 devices and simulators), like `core-android` for Android.
- **JavaScript engine:** iOS doesn't allow V8's JIT in apps; core's doctrenderer can use JavaScriptCore instead, which editors-engine has to be checked with.
- **App shell:** which iOS app hosts the editors (file manager, accounts, Nextcloud).
