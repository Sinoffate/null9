# On its own, it builds the test. Under Linux, the share part builds the rest by itself.
cmake_minimum_required(VERSION 3.24)
project(hw_share LANGUAGES CXX)

# NVIDIA's description of its driver's functions, under the MIT licence, as FFmpeg keeps it.
# Version 12.0 needs a driver from 2022 or later. Nothing of NVIDIA is linked or shipped.
set(nvenc_header "${CMAKE_CURRENT_BINARY_DIR}/nvenc/nvEncodeAPI.h")
file(DOWNLOAD
  "https://raw.githubusercontent.com/FFmpeg/nv-codec-headers/n12.0.16.1/include/ffnvcodec/nvEncodeAPI.h"
  "${nvenc_header}"
  EXPECTED_HASH SHA256=808db2a21232839ee8a6057601f1964e90b20385f6dbf080f3cd33f6470c66c4)

if(NOT WIN32)
  add_library(hw_share STATIC linux/h264_headers.cc linux/nvenc.cc linux/vaapi.cc)
  add_executable(hw-share-test linux/hw_share_test.cc)
  add_executable(made-up-test linux/hw_share_test.cc linux/made_up_device.cc)
  set_target_properties(made-up-test PROPERTIES ENABLE_EXPORTS ON)
  # Only its headers are used, because the library may not be there.
  find_path(va_headers va/va.h REQUIRED)
  add_library(null9_drv_video MODULE linux/made_up_driver.cc)
  set_target_properties(null9_drv_video PROPERTIES PREFIX "")
  foreach(target hw_share hw-share-test made-up-test null9_drv_video)
    target_compile_features(${target} PRIVATE cxx_std_17)
    target_compile_options(${target} PRIVATE -Wall -Wextra -Werror)
    target_include_directories(${target} SYSTEM PRIVATE
      "${CMAKE_CURRENT_BINARY_DIR}/nvenc" "${va_headers}")
  endforeach()
  find_package(Threads REQUIRED)
  target_link_libraries(hw_share PUBLIC Threads::Threads ${CMAKE_DL_LIBS})
  # So that it also runs on a computer with an older C++ library.
  target_link_libraries(made-up-test PRIVATE hw_share)
  target_link_libraries(hw-share-test PRIVATE hw_share -static-libgcc -static-libstdc++)
  enable_testing()
  add_test(NAME made-up COMMAND made-up-test made-up)
  set_tests_properties(made-up PROPERTIES ENVIRONMENT
    "LIBVA_DRIVER_NAME=null9;LIBVA_DRIVERS_PATH=${CMAKE_CURRENT_BINARY_DIR}")
  return()
endif()

add_library(hw_share STATIC media_foundation.cc nvenc.cc small_picture.cc to_nv12.cc)
target_include_directories(hw_share SYSTEM PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/nvenc")
target_compile_features(hw_share PUBLIC cxx_std_17)
target_compile_definitions(hw_share PRIVATE NOMINMAX UNICODE _UNICODE)
target_compile_options(hw_share PRIVATE /W4 /WX /EHsc)
target_include_directories(hw_share PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(hw_share PRIVATE
  d3d11.lib d3dcompiler.lib dxgi.lib mfplat.lib mfuuid.lib ole32.lib strmiids.lib)

if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
  add_executable(hw-share-test hw_share_test.cc)
  # TRIAL ONLY, for issue 627.
  add_executable(two-sizes-test hw_share_test.cc)
  target_compile_definitions(two-sizes-test PRIVATE TWO_SIZES)
  # It leaves out some of the functions of the other test.
  target_compile_options(two-sizes-test PRIVATE /wd4505)
  foreach(test hw-share-test two-sizes-test)
    target_compile_definitions(${test} PRIVATE NOMINMAX UNICODE _UNICODE)
    target_compile_options(${test} PRIVATE /W4 /WX /EHsc)
    target_link_libraries(${test} PRIVATE
      hw_share d3d11.lib d3dcompiler.lib dxgi.lib mfplat.lib mfuuid.lib ole32.lib pdh.lib
      winmm.lib wmcodecdspuuid.lib)
  endforeach()
  # So that it also runs on a computer without Microsoft's runtime.
  set_target_properties(hw_share hw-share-test two-sizes-test PROPERTIES
    MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
endif()
