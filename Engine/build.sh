#!/bin/sh
# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only

# Builds EOEngine.xcframework (Engine/build) for the Swift package, one slice per platform
# whose core libraries are given:
#
#   EDITORS_ENGINE_DIR  editors-engine checkout
#   CORE_SOURCE_DIR     core checkout (headers)
#   CORE_LIBS_MAC       core built for macOS (runtime dir with lib*.dylib)
#   CORE_LIBS_IOS, CORE_LIBS_IOS_SIM   core built for iOS devices and simulators (optional)
#   BUILD_DIR           build trees (default: Engine/build); the xcframework goes to Engine/build
#   EO_RUNTIME_DIR      runtime (sdkjs, fonts, DoctRenderer.config) to put into the tests'
#                       resources, with EO_SAMPLE_DOCX, for running them on a device (optional)
#
# With iOS slices, core's frameworks become xcframeworks too (Engine/build/core); the package
# uses them when EO_CORE_FRAMEWORKS is set (see Package.swift).
set -eu

ENGINE_DIR=$(cd "$(dirname "$0")" && pwd)
BUILD_DIR=${BUILD_DIR:-$ENGINE_DIR/build}
: "${EDITORS_ENGINE_DIR:?}" "${CORE_SOURCE_DIR:?}"

FRAMEWORKS=""

# slice name, core libraries, extra cmake arguments
build_slice() {
    name=$1 libs=$2
    shift 2
    cmake -S "$ENGINE_DIR" -B "$BUILD_DIR/$name" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DEDITORS_ENGINE_DIR="$EDITORS_ENGINE_DIR" -DCORE_SOURCE_DIR="$CORE_SOURCE_DIR" -DCORE_LIBS_DIR="$libs" "$@"
    cmake --build "$BUILD_DIR/$name" --target eoengine
    framework=$BUILD_DIR/$name/editors-engine/EOEngine.framework
    # macOS frameworks are versioned: CMake links Headers and Resources to the top, not Modules
    [ -d "$framework/Versions" ] && ln -sfh Versions/Current/Modules "$framework/Modules"
    FRAMEWORKS="$FRAMEWORKS -framework $framework"
}

[ -n "${CORE_LIBS_MAC:-}" ] && build_slice macos "$CORE_LIBS_MAC" -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0
[ -n "${CORE_LIBS_IOS:-}" ] && build_slice ios "$CORE_LIBS_IOS" \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0
[ -n "${CORE_LIBS_IOS_SIM:-}" ] && build_slice ios-sim "$CORE_LIBS_IOS_SIM" \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphonesimulator -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0
[ -n "$FRAMEWORKS" ] || { echo "Set CORE_LIBS_MAC, CORE_LIBS_IOS or CORE_LIBS_IOS_SIM" >&2; exit 1; }

# core's frameworks, from the iOS slices that were built
core_slices=""
for libs in ${CORE_LIBS_IOS:-} ${CORE_LIBS_IOS_SIM:-}; do core_slices="$core_slices $libs"; done
if [ -n "$core_slices" ]; then
    rm -rf "$ENGINE_DIR/build/core"
    mkdir -p "$ENGINE_DIR/build/core"
    first=$(echo $core_slices | cut -d' ' -f1)
    for framework in "$first"/*.framework; do
        name=$(basename "$framework" .framework)
        args=""
        for libs in $core_slices; do args="$args -framework $libs/$name.framework"; done
        # shellcheck disable=SC2086
        xcodebuild -create-xcframework $args -output "$ENGINE_DIR/build/core/$name.xcframework" >/dev/null
    done
fi

# The tests' resources for a device: the runtime without core's libraries, and the sample
if [ -n "${EO_RUNTIME_DIR:-}" ]; then
    resources=$ENGINE_DIR/Tests/EditorsEngineTests/TestData
    rm -rf "$resources"
    mkdir -p "$resources/runtime"
    cp -R "$EO_RUNTIME_DIR/DoctRenderer.config" "$EO_RUNTIME_DIR/sdkjs" "$EO_RUNTIME_DIR/fonts" "$EO_RUNTIME_DIR/empty" "$resources/runtime/"
    cp "${EO_SAMPLE_DOCX:?}" "$resources/sample.docx"
fi

rm -rf "$ENGINE_DIR/build/EOEngine.xcframework"
# shellcheck disable=SC2086
xcodebuild -create-xcframework $FRAMEWORKS -output "$ENGINE_DIR/build/EOEngine.xcframework"
