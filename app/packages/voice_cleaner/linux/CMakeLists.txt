cmake_minimum_required(VERSION 3.10)
project(voice_cleaner LANGUAGES CXX)

add_library(voice_cleaner_plugin SHARED "../native/voice_cleaner_plugin.cc")
apply_standard_settings(voice_cleaner_plugin)
target_compile_features(voice_cleaner_plugin PRIVATE cxx_std_17)
# libwebrtc's headers forget this one.
target_compile_options(voice_cleaner_plugin PRIVATE -include cstdint)
target_compile_definitions(voice_cleaner_plugin PRIVATE RTC_DESKTOP_DEVICE)
set_target_properties(voice_cleaner_plugin PROPERTIES
  CXX_VISIBILITY_PRESET hidden
  BUILD_RPATH "\$ORIGIN")
target_include_directories(voice_cleaner_plugin PRIVATE
  $<TARGET_PROPERTY:flutter_webrtc_plugin,INCLUDE_DIRECTORIES>)
target_link_libraries(voice_cleaner_plugin PRIVATE
  flutter_webrtc_plugin flutter PkgConfig::GTK)

set(voice_cleaner_bundled_libraries
  $<TARGET_FILE:voice_cleaner_plugin>
  PARENT_SCOPE)
