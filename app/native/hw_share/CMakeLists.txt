# Only for Windows. On its own, it builds the test.
cmake_minimum_required(VERSION 3.15)
project(hw_share LANGUAGES CXX)

add_library(hw_share STATIC encoder.cc to_nv12.cc)
target_compile_features(hw_share PUBLIC cxx_std_17)
target_compile_definitions(hw_share PRIVATE NOMINMAX UNICODE _UNICODE)
target_compile_options(hw_share PRIVATE /W4 /WX /EHsc)
target_include_directories(hw_share PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(hw_share PRIVATE
  d3d11.lib d3dcompiler.lib dxgi.lib mf.lib mfplat.lib mfuuid.lib ole32.lib strmiids.lib)

if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
  add_executable(hw-share-test hw_share_test.cc)
  target_compile_definitions(hw-share-test PRIVATE NOMINMAX UNICODE _UNICODE)
  target_compile_options(hw-share-test PRIVATE /W4 /WX /EHsc)
  target_link_libraries(hw-share-test PRIVATE
    hw_share d3d11.lib d3dcompiler.lib dxgi.lib mfplat.lib mfuuid.lib ole32.lib pdh.lib
    winmm.lib wmcodecdspuuid.lib)
  # So that it also runs on a computer without Microsoft's runtime.
  set_target_properties(hw_share hw-share-test PROPERTIES
    MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
endif()
