cmake_minimum_required(VERSION 3.22)
project(null9_jam_homes C CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()
# One file that needs nothing else installed.
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
set(CMAKE_POLICY_DEFAULT_CMP0091 NEW)
set(OPENSSL_USE_STATIC_LIBS ON)
set(OPENSSL_MSVC_STATIC_RT ON)

include(FetchContent)
set(NO_MEDIA ON)
set(NO_WEBSOCKET ON)
set(NO_EXAMPLES ON)
set(NO_TESTS ON)
set(BUILD_SHARED_LIBS OFF)
set(BUILD_SHARED_DEPS_LIBS OFF)
# Version 0.25.1, the same as in the trial above.
FetchContent_Declare(libdatachannel
  GIT_REPOSITORY https://github.com/paullouisageneau/libdatachannel.git
  GIT_TAG a4baabcb729bad013abf4770aa0863d17a014f4e)
# Version 1.6.1.
FetchContent_Declare(opus
  GIT_REPOSITORY https://github.com/xiph/opus.git
  GIT_TAG 22244de5a79bd1d6d623c32e72bf1954b56235be)
# Version 0.11.26. Only its one header is used.
FetchContent_Declare(miniaudio
  GIT_REPOSITORY https://github.com/mackron/miniaudio.git
  GIT_TAG 877ea4a7c2601c7b0f2a44e83dfac42e6470fea6
  SOURCE_SUBDIR none)
set(OPUS_STATIC_RUNTIME ON)
FetchContent_MakeAvailable(libdatachannel opus miniaudio)
find_package(OpenSSL REQUIRED)

add_library(parts STATIC link.cpp card.cpp)
target_include_directories(parts PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})
target_include_directories(parts SYSTEM PUBLIC ${miniaudio_SOURCE_DIR})
target_link_libraries(parts PUBLIC LibDataChannel::LibDataChannelStatic OpenSSL::Crypto Opus::opus ${CMAKE_DL_LIBS})
add_executable(jam-homes homes.cpp)
add_executable(jam-homes-test test.cpp)
foreach(program jam-homes jam-homes-test)
  target_link_libraries(${program} PRIVATE parts)
  if(WIN32)
    target_link_libraries(${program} PRIVATE winmm)
  endif()
endforeach()
if(MSVC)
  add_compile_definitions(NOMINMAX WIN32_LEAN_AND_MEAN _CRT_SECURE_NO_WARNINGS)
  foreach(target jam-homes jam-homes-test)
    target_compile_options(${target} PRIVATE /W4 /WX /utf-8 /external:anglebrackets /external:W0)
  endforeach()
  target_compile_definitions(parts PUBLIC NOMINMAX WIN32_LEAN_AND_MEAN _CRT_SECURE_NO_WARNINGS)
else()
  foreach(target jam-homes jam-homes-test)
    target_compile_options(${target} PRIVATE -Wall -Wextra -Werror)
    target_link_options(${target} PRIVATE -static-libstdc++ -static-libgcc)
  endforeach()
endif()
enable_testing()
add_test(NAME parts COMMAND jam-homes-test)

# Goes with every download, because the program holds the code of others.
find_file(OPENSSL_LICENSE NAMES copyright Apache-2.0
  PATHS "${VCPKG_INSTALLED_DIR}/${VCPKG_TARGET_TRIPLET}/share/openssl" /usr/share/common-licenses NO_DEFAULT_PATH REQUIRED)
set(LICENSES "This program holds the code of the projects below, without changes. Its own source and the exact versions are in\nhttps://github.com/Sinoffate/null9/tree/main/tests/jam/homes\n")
foreach(part
    "libdatachannel, https://github.com/paullouisageneau/libdatachannel|${libdatachannel_SOURCE_DIR}/LICENSE"
    "libjuice, https://github.com/paullouisageneau/libjuice|${libdatachannel_SOURCE_DIR}/deps/libjuice/LICENSE"
    "usrsctp, https://github.com/sctplab/usrsctp|${libdatachannel_SOURCE_DIR}/deps/usrsctp/LICENSE.md"
    "plog, https://github.com/SergiusTheBest/plog|${libdatachannel_SOURCE_DIR}/deps/plog/LICENSE"
    "Opus, https://github.com/xiph/opus|${opus_SOURCE_DIR}/COPYING"
    "miniaudio, https://github.com/mackron/miniaudio|${miniaudio_SOURCE_DIR}/LICENSE"
    "OpenSSL, https://github.com/openssl/openssl|${OPENSSL_LICENSE}")
  string(REPLACE "|" ";" part "${part}")
  list(GET part 0 name)
  list(GET part 1 file)
  file(READ "${file}" text)
  string(APPEND LICENSES "\n\n==================== ${name}\n\n${text}")
endforeach()
file(WRITE "${CMAKE_BINARY_DIR}/LICENSES.txt" "${LICENSES}")
