cmake_minimum_required(VERSION 3.10)
project(camera_background LANGUAGES CXX)

add_library(camera_background_plugin SHARED "../native/camera_background_plugin.cc")
apply_standard_settings(camera_background_plugin)
target_compile_features(camera_background_plugin PRIVATE cxx_std_17)
# libwebrtc's headers forget this one.
target_compile_options(camera_background_plugin PRIVATE -include cstdint)
target_compile_definitions(camera_background_plugin PRIVATE RTC_DESKTOP_DEVICE)
set_target_properties(camera_background_plugin PROPERTIES
  CXX_VISIBILITY_PRESET hidden
  BUILD_RPATH "\$ORIGIN")
target_include_directories(camera_background_plugin PRIVATE
  $<TARGET_PROPERTY:flutter_webrtc_plugin,INCLUDE_DIRECTORIES>)
target_link_libraries(camera_background_plugin PRIVATE
  flutter_webrtc_plugin flutter PkgConfig::GTK)

set(camera_background_bundled_libraries
  $<TARGET_FILE:camera_background_plugin>
  PARENT_SCOPE)

# The library with WebRTC itself, which makes the pictures.
get_target_property(webrtc_library flutter_webrtc_plugin LINK_LIBRARIES)
list(FILTER webrtc_library INCLUDE REGEX "libwebrtc")
target_link_libraries(camera_background_plugin PRIVATE ${webrtc_library})
