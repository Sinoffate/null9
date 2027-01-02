# The library with the web view for YouTube's player under Linux. The app runs without it.
cmake_minimum_required(VERSION 3.13)
project(youtube LANGUAGES CXX)

find_package(PkgConfig REQUIRED)
pkg_check_modules(WEBKIT IMPORTED_TARGET webkit2gtk-4.1)
if(NOT WEBKIT_FOUND)
  message(WARNING "No webkit2gtk-4.1: YouTube opens in the browser instead.")
  return()
endif()

add_library(null9_youtube SHARED youtube_linux.cc)
target_compile_features(null9_youtube PRIVATE cxx_std_17)
target_compile_options(null9_youtube PRIVATE -Wall -Werror)
set_target_properties(null9_youtube PROPERTIES
  CXX_VISIBILITY_PRESET hidden
  PREFIX "lib")
target_link_libraries(null9_youtube PRIVATE PkgConfig::WEBKIT)
