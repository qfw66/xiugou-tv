# The media_kit 1.0.11 runtime contains a libxml2 reinitialization bug.
# Replace only libmpv (and supply its Vulkan loader); retain plugin/ANGLE binaries.
# Archive and extracted DLL hashes are independent pins. Never fall back to the
# plugin's older DLL when fetching, extracting, or validating a pin fails.

function(xgtv_verified_archive name url archive_sha256)
  set(cache_dir "${CMAKE_BINARY_DIR}/xgtv-runtime/${archive_sha256}")
  set(archive "${cache_dir}/${name}")
  file(MAKE_DIRECTORY "${cache_dir}")
  xgtv_copy_verified_archive("${XGTV_MEDIA_CACHE}/${name}" "${archive}" "${archive_sha256}")
  if(NOT EXISTS "${archive}")
    message(STATUS "Downloading pinned XGTV runtime: ${name}")
    file(DOWNLOAD "${url}" "${archive}.download"
      EXPECTED_HASH "SHA256=${archive_sha256}"
      TLS_VERIFY ON TIMEOUT 300 INACTIVITY_TIMEOUT 60
      STATUS download_status)
    list(GET download_status 0 download_code)
    if(NOT download_code EQUAL 0)
      message(FATAL_ERROR "XGTV runtime download failed: ${download_status}")
    endif()
    file(RENAME "${archive}.download" "${archive}")
  endif()
  file(SHA256 "${archive}" actual_archive_sha256)
  if(NOT actual_archive_sha256 STREQUAL archive_sha256)
    message(FATAL_ERROR "XGTV runtime archive hash mismatch: ${archive}")
  endif()
  xgtv_copy_verified_archive("${archive}" "${XGTV_MEDIA_CACHE}/${name}" "${archive_sha256}")

  set(extracted "${cache_dir}/extracted")
  if(NOT EXISTS "${extracted}/.xgtv-complete")
    file(MAKE_DIRECTORY "${extracted}")
    execute_process(COMMAND "${CMAKE_COMMAND}" -E tar xf "${archive}"
      WORKING_DIRECTORY "${extracted}" RESULT_VARIABLE extract_result)
    if(NOT extract_result EQUAL 0)
      message(FATAL_ERROR "XGTV runtime extraction failed: ${name}")
    endif()
    file(WRITE "${extracted}/.xgtv-complete" "${archive_sha256}\n")
  endif()
  set(${name}_DIR "${extracted}" PARENT_SCOPE)
endfunction()

function(xgtv_verify_runtime file_path expected_sha256)
  if(NOT EXISTS "${file_path}")
    message(FATAL_ERROR "Pinned XGTV runtime file is missing: ${file_path}")
  endif()
  file(SHA256 "${file_path}" actual_sha256)
  if(NOT actual_sha256 STREQUAL expected_sha256)
    message(FATAL_ERROR "Pinned XGTV runtime file hash mismatch: ${file_path}")
  endif()
endfunction()

if(NOT CMAKE_SIZEOF_VOID_P EQUAL 8
    OR FLUTTER_TARGET_PLATFORM STREQUAL "windows-arm64"
    OR CMAKE_GENERATOR_PLATFORM MATCHES "[Aa][Rr][Mm]64")
  message(FATAL_ERROR "The pinned XGTV media runtime requires Windows x86_64")
endif()

xgtv_verified_archive(mpv.7z
  "https://github.com/shinchiro/mpv-winbuild-cmake/releases/download/20261111/mpv-dev-x86_64-20261111-git-bcde6b93cc.7z"
  "273c079b11ea5575822f972756f4c9a71149a5c10130353abeb8586738938452")
set(XGTV_MPV_DLL "${mpv.7z_DIR}/libmpv-2.dll")
set(XGTV_MPV_DLL_SHA256 "88504ee5560942a955405e99dfb5971368e4cf851321f36565bf2a667271db1b")
xgtv_verify_runtime("${XGTV_MPV_DLL}" "${XGTV_MPV_DLL_SHA256}")

xgtv_verified_archive(vulkan.zip
  "https://sdk.lunarg.com/sdk/download/1.4.363.0/windows/VulkanRT-X64-1.4.363.0-Components.zip"
  "a25a927aa8b9f0371048f1861cf88ac3b9bc9b1fb332c42d897c8ab32695769a")
set(XGTV_VULKAN_ROOT "${vulkan.zip_DIR}/VulkanRT-X64-1.4.363.0-Components")
set(XGTV_VULKAN_DLL "${XGTV_VULKAN_ROOT}/x64/vulkan-1.dll")
set(XGTV_VULKAN_DLL_SHA256 "e1fcfc9489beefa6a6d9d11d6c7517f6a2b7f16e0d3fb8f4103bee0210f314a3")
xgtv_verify_runtime("${XGTV_VULKAN_DLL}" "${XGTV_VULKAN_DLL_SHA256}")

set(xgtv_other_plugin_libraries "")
set(xgtv_original_mpv_count 0)
foreach(plugin_library IN LISTS PLUGIN_BUNDLED_LIBRARIES)
  get_filename_component(library_name "${plugin_library}" NAME)
  string(TOLOWER "${library_name}" library_name)
  if(library_name STREQUAL "libmpv-2.dll")
    math(EXPR xgtv_original_mpv_count "${xgtv_original_mpv_count} + 1")
  elseif(NOT library_name STREQUAL "vulkan-1.dll")
    list(APPEND xgtv_other_plugin_libraries "${plugin_library}")
  endif()
endforeach()
if(NOT xgtv_original_mpv_count EQUAL 1)
  message(FATAL_ERROR "Expected one media_kit libmpv entry, found ${xgtv_original_mpv_count}")
endif()
set(PLUGIN_BUNDLED_LIBRARIES ${xgtv_other_plugin_libraries}
  "${XGTV_MPV_DLL}" "${XGTV_VULKAN_DLL}")

set(XGTV_RUNTIME_LICENSE_FILES
  "${CMAKE_CURRENT_LIST_DIR}/../licenses/mpv-Copyright.txt"
  "${CMAKE_CURRENT_LIST_DIR}/../licenses/mpv-LICENSE.GPL.txt"
  "${CMAKE_CURRENT_LIST_DIR}/../licenses/FFmpeg-COPYING.GPLv3.txt"
  "${CMAKE_CURRENT_LIST_DIR}/../licenses/libxml2-Copyright.txt"
  "${CMAKE_CURRENT_LIST_DIR}/../licenses/Vulkan-Loader-LICENSE.txt"
  "${CMAKE_CURRENT_LIST_DIR}/../licenses/Vulkan-Loader-Apache-2.0.txt"
  "${CMAKE_CURRENT_LIST_DIR}/../licenses/runtime-notices.txt"
  "${XGTV_VULKAN_ROOT}/VulkanRT-License.txt")
