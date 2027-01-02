# Only for Windows. On its own, it builds the test.
cmake_minimum_required(VERSION 3.24)
project(hw_watch LANGUAGES CXX RC)

function(set_up target)
  target_compile_features(${target} PUBLIC cxx_std_17)
  target_compile_definitions(${target} PRIVATE NOMINMAX UNICODE _UNICODE WIN32_LEAN_AND_MEAN)
  target_compile_options(${target} PRIVATE
    $<$<COMPILE_LANGUAGE:CXX>:/W4 /WX /EHsc /guard:cf>)
endfunction()

# The app's side. It has no decoder in it.
add_library(hw_watch STATIC card.cc stream.cc)
target_include_directories(hw_watch PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(hw_watch PRIVATE advapi32.lib userenv.lib)
set_up(hw_watch)

add_library(hw_watch_program STATIC
  av1_decoder.cc av1_filter.cc decoder.cc driver.cc h264_filter.cc h265_decoder.cc h265_filter.cc
  on_card.cc program.cc)
target_include_directories(hw_watch_program PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(hw_watch_program PRIVATE
  d3d11.lib dxgi.lib dxguid.lib mfplat.lib mfuuid.lib ole32.lib strmiids.lib wmcodecdspuuid.lib)
set_up(hw_watch_program)

add_executable(null9-decode WIN32 main.cc null9_decode.rc)
target_link_libraries(null9-decode PRIVATE hw_watch_program)
target_link_options(null9-decode PRIVATE /guard:cf /CETCOMPAT)
set_up(null9-decode)

# So that it finds no library in the app's folder, which Windows doesn't let it read.
set(static_runtime null9-decode hw_watch_program)

if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
  # It can also decode on the processor, for machines without a graphics card.
  target_compile_definitions(hw_watch_program PRIVATE NULL9_DECODE_TEST)

  # The encoder makes the streams.
  add_subdirectory(../hw_share hw_share)
  add_executable(hw-watch-test hw_watch_test.cc)
  target_link_libraries(hw-watch-test PRIVATE
    hw_watch hw_watch_program hw_share d3d11.lib dxgi.lib ole32.lib pdh.lib winmm.lib ws2_32.lib)
  target_compile_definitions(hw-watch-test PRIVATE _WINSOCK_DEPRECATED_NO_WARNINGS)
  set_up(hw-watch-test)
  list(APPEND static_runtime hw_watch hw_share hw-watch-test)
endif()
set_target_properties(${static_runtime} PROPERTIES
  MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
