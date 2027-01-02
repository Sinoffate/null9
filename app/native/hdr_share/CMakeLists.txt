# Part of the Windows app through ../fix_flutter_webrtc.cmake. On its own, it builds the test.
cmake_minimum_required(VERSION 3.15)
project(hdr_share LANGUAGES CXX)

add_library(hdr_share STATIC displays.cc hdr_share.cc to_sdr.cc)
# Windows' own headers need 20. What includes our headers can stay at 17.
target_compile_features(hdr_share PUBLIC cxx_std_17 PRIVATE cxx_std_20)
target_compile_definitions(hdr_share PRIVATE NOMINMAX UNICODE _UNICODE)
target_compile_options(hdr_share PRIVATE /W4 /WX /EHsc)
target_include_directories(hdr_share PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(hdr_share PRIVATE
  d3d11.lib d3dcompiler.lib dwmapi.lib dxgi.lib ole32.lib runtimeobject.lib user32.lib)

if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
  add_executable(hdr-share-test hdr_share_test.cc)
  target_compile_definitions(hdr-share-test PRIVATE NOMINMAX UNICODE _UNICODE)
  target_compile_options(hdr-share-test PRIVATE /W4 /WX /EHsc)
  target_link_libraries(hdr-share-test PRIVATE hdr_share d3d11.lib dxgi.lib gdi32.lib user32.lib)
  # So that it also runs on a computer without Microsoft's runtime.
  set_target_properties(hdr_share hdr-share-test PROPERTIES
    MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
endif()
