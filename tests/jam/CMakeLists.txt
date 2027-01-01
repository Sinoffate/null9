cmake_minimum_required(VERSION 3.24)
project(null9_jam_trial CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

include(FetchContent)
set(NO_MEDIA ON)
set(NO_WEBSOCKET ON)
set(NO_EXAMPLES ON)
set(NO_TESTS ON)
set(BUILD_SHARED_LIBS OFF)
set(BUILD_SHARED_DEPS_LIBS OFF)
# Version 0.25.1. It connects two programs in the way that WebRTC's data channels do.
FetchContent_Declare(libdatachannel
  GIT_REPOSITORY https://github.com/paullouisageneau/libdatachannel.git
  GIT_TAG a4baabcb729bad013abf4770aa0863d17a014f4e)
FetchContent_MakeAvailable(libdatachannel)

find_package(OpenSSL REQUIRED)
find_package(PkgConfig REQUIRED)
pkg_check_modules(SOUND REQUIRED IMPORTED_TARGET jack opus)

add_executable(jam jam.cpp)
target_compile_options(jam PRIVATE -Wall -Wextra -Werror)
target_link_libraries(jam PRIVATE LibDataChannel::LibDataChannelStatic OpenSSL::Crypto PkgConfig::SOUND)
