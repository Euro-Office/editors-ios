# SPDX-FileCopyrightText: 2026 Euro-Office contributors
# SPDX-License-Identifier: AGPL-3.0-only

# The engine for iOS and macOS: editors-engine with its Objective-C++ binding (EOEngine.h),
# one framework (EOEngine.framework). build.sh passes EDITORS_ENGINE_DIR and core's directories.
cmake_minimum_required(VERSION 3.22)
project(eo_editors_ios CXX OBJCXX)

set(EDITORS_ENGINE_DIR "" CACHE PATH "editors-engine checkout")
add_subdirectory("${EDITORS_ENGINE_DIR}" editors-engine)

set(EO_BINDING_HEADER "${CMAKE_CURRENT_SOURCE_DIR}/EOEngine.h")
set(EO_BINDING_SOURCE "${CMAKE_CURRENT_SOURCE_DIR}/EOEngine.mm")
set(EO_MODULE_MAP "${CMAKE_CURRENT_BINARY_DIR}/module.modulemap")
file(WRITE "${EO_MODULE_MAP}" "framework module EOEngine {\n    umbrella header \"EOEngine.h\"\n    export *\n}\n")
target_sources(eoengine PRIVATE "${EO_BINDING_HEADER}" "${EO_BINDING_SOURCE}" "${EO_MODULE_MAP}")
set_source_files_properties("${EO_BINDING_SOURCE}" TARGET_DIRECTORY eoengine PROPERTIES COMPILE_OPTIONS -fobjc-arc)
set_source_files_properties("${EO_MODULE_MAP}" TARGET_DIRECTORY eoengine PROPERTIES MACOSX_PACKAGE_LOCATION Modules)
target_link_libraries(eoengine PRIVATE "-framework Foundation" "-framework CoreGraphics")
set_target_properties(eoengine PROPERTIES
    FRAMEWORK TRUE
    OUTPUT_NAME EOEngine
    PUBLIC_HEADER "${EO_BINDING_HEADER}"
    MACOSX_FRAMEWORK_IDENTIFIER org.eurooffice.EOEngine
    INSTALL_NAME_DIR "@rpath"
    BUILD_WITH_INSTALL_NAME_DIR ON
)
if(IOS)
    # core's frameworks are embedded next to EOEngine.framework
    set_target_properties(eoengine PROPERTIES BUILD_RPATH "@loader_path/..")
else()
    # ponytail: core's dylibs are found at their build path (macOS development only)
    set_target_properties(eoengine PROPERTIES BUILD_RPATH "${CORE_LIBS_DIR}")
endif()
