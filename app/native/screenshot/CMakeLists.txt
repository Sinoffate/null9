# Part of the Windows app, as a library that lib/screenshots/screen_camera.dart opens. On its
# own, it builds the test.
cmake_minimum_required(VERSION 3.15)
project(null9_screenshot LANGUAGES CXX)

if(NOT TARGET hdr_share)
  add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/../hdr_share" hdr_share)
endif()

add_library(null9_screenshot SHARED screenshot.cc)
target_compile_features(null9_screenshot PRIVATE cxx_std_17)
target_compile_definitions(null9_screenshot PRIVATE NOMINMAX UNICODE _UNICODE)
target_compile_options(null9_screenshot PRIVATE /W4 /WX /EHsc)
target_include_directories(null9_screenshot PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(null9_screenshot PRIVATE
  hdr_share d3d11.lib dwmapi.lib gdi32.lib shcore.lib user32.lib)

if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
  add_executable(null9-screenshot-test screenshot_test.cc)
  target_compile_features(null9-screenshot-test PRIVATE cxx_std_17)
  target_compile_definitions(null9-screenshot-test PRIVATE NOMINMAX UNICODE _UNICODE)
  target_compile_options(null9-screenshot-test PRIVATE /W4 /WX /EHsc)
  target_link_libraries(null9-screenshot-test PRIVATE null9_screenshot dwmapi.lib gdi32.lib user32.lib)
endif()
