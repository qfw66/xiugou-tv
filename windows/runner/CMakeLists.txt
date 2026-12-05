cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "desktop_integration.cpp"
  "main.cpp"
  "native_playback_channel.cpp"
  "native_playback_texture.cpp"
  "native_playback_mf.cpp"
  "process_job.cpp"
  "site_detail_webview_channel.cpp"
  "utils.cpp"
  "webdav_secrets.cpp"
  "webdav_secrets_channel.cpp"
  "win32_window.cpp"
  "window_fullscreen.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})
# window_fullscreen.* 含中文注释（UTF-8 无 BOM），避免中文代码页下 C4819 被 /WX 升级为错误。
target_compile_options(${BINARY_NAME} PRIVATE /utf-8)

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "crypt32.lib" shell32 user32 comctl32)

option(XIUGOU_DESKTOP_INTEGRATION_TESTS "Build local desktop integration checks" OFF)
if(XIUGOU_DESKTOP_INTEGRATION_TESTS)
  include("${CMAKE_SOURCE_DIR}/../test/native/desktop_integration_tests.cmake")
endif()
# MF entry points are resolved by the backend at runtime; mfuuid is GUID data.
target_link_libraries(${BINARY_NAME} PRIVATE mfuuid uuid ole32 oleaut32
  propsys d3d11 urlmon shlwapi)
include(native_playback_mdk.cmake)
# Adds native_playback_mdk.cpp even when building without the optional SDK.
xiugou_add_mdk(${BINARY_NAME})
include(site_detail_webview.cmake)
xiugou_add_site_detail_webview(${BINARY_NAME})
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
