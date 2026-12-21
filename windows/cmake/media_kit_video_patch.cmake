# Patch media_kit_video 1.3.1 Windows VideoOutput::Resize race condition.
# Upstream assigns texture_id_ = RegisterTexture(...) before inserting into
# textures_ / pixel_buffer_textures_ under textures_mutex_, causing concurrent
# Flutter raster repaints to throw std::out_of_range from textures_.at(...)
# across flutter_windows.dll's noexcept callback boundary (0xc0000409 abort).

if(NOT TARGET media_kit_video_plugin)
  message(FATAL_ERROR "Expected media_kit_video_plugin target before applying texture race patch.")
endif()

get_target_property(XGTV_MKV_SOURCE_DIR media_kit_video_plugin SOURCE_DIR)
get_target_property(XGTV_MKV_SOURCES media_kit_video_plugin SOURCES)

set(XGTV_MKV_HEADER "${XGTV_MKV_SOURCE_DIR}/video_output.h")
if(NOT EXISTS "${XGTV_MKV_HEADER}")
  message(FATAL_ERROR "Expected media_kit_video header missing: ${XGTV_MKV_HEADER}")
endif()

set(XGTV_MKV_EXPECTED_HEADER_SHA256
  "e276c8b80e9e117d60713b3b25b12ddb0df1878a2c076fe946847ac7eec7c17a")
file(SHA256 "${XGTV_MKV_HEADER}" XGTV_MKV_ACTUAL_HEADER_SHA256)
if(NOT XGTV_MKV_ACTUAL_HEADER_SHA256 STREQUAL XGTV_MKV_EXPECTED_HEADER_SHA256)
  message(FATAL_ERROR
    "media_kit_video video_output.h changed (expected ${XGTV_MKV_EXPECTED_HEADER_SHA256}, "
    "got ${XGTV_MKV_ACTUAL_HEADER_SHA256}); review windows/patches/media_kit_video/video_output.cc.")
endif()

get_filename_component(XGTV_MKV_PATCHED_VIDEO_OUTPUT
  "${CMAKE_CURRENT_LIST_DIR}/../patches/media_kit_video/video_output.cc" ABSOLUTE)
if(NOT EXISTS "${XGTV_MKV_PATCHED_VIDEO_OUTPUT}")
  message(FATAL_ERROR "Patched media_kit_video source missing: ${XGTV_MKV_PATCHED_VIDEO_OUTPUT}")
endif()

set(XGTV_MKV_NEW_SOURCES "")
set(XGTV_MKV_REPLACED 0)
foreach(src IN LISTS XGTV_MKV_SOURCES)
  get_filename_component(src_name "${src}" NAME)
  if(src_name STREQUAL "video_output.cc")
    list(APPEND XGTV_MKV_NEW_SOURCES "${XGTV_MKV_PATCHED_VIDEO_OUTPUT}")
    math(EXPR XGTV_MKV_REPLACED "${XGTV_MKV_REPLACED} + 1")
  elseif(IS_ABSOLUTE "${src}")
    list(APPEND XGTV_MKV_NEW_SOURCES "${src}")
  else()
    list(APPEND XGTV_MKV_NEW_SOURCES "${XGTV_MKV_SOURCE_DIR}/${src}")
  endif()
endforeach()

if(NOT XGTV_MKV_REPLACED EQUAL 1)
  message(FATAL_ERROR
    "Expected one video_output.cc entry in media_kit_video_plugin SOURCES, found ${XGTV_MKV_REPLACED}")
endif()

set_target_properties(media_kit_video_plugin PROPERTIES SOURCES "${XGTV_MKV_NEW_SOURCES}")
target_include_directories(media_kit_video_plugin PRIVATE "${XGTV_MKV_SOURCE_DIR}")
message(STATUS "Applied thread-safe media_kit_video video_output.cc patch.")
