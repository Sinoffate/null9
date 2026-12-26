cmake_minimum_required(VERSION 3.15)
project(voice_cleaner LANGUAGES CXX)

add_library(voice_cleaner_plugin SHARED "../native/voice_cleaner_plugin.cc")
apply_standard_settings(voice_cleaner_plugin)
target_compile_definitions(voice_cleaner_plugin PRIVATE
  LIB_WEBRTC_API_DLL RTC_DESKTOP_DEVICE)
target_include_directories(voice_cleaner_plugin PRIVATE
  $<TARGET_PROPERTY:flutter_webrtc_plugin,INCLUDE_DIRECTORIES>)
target_link_libraries(voice_cleaner_plugin PRIVATE
  flutter_webrtc_plugin flutter flutter_wrapper_plugin)

set(voice_cleaner_bundled_libraries
  $<TARGET_FILE:voice_cleaner_plugin>
  PARENT_SCOPE)
