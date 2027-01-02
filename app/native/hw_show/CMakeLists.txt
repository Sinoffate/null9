# Part of the Windows app through ../fix_flutter_webrtc.cmake. On its own, it builds the test.
cmake_minimum_required(VERSION 3.15)
project(hw_show LANGUAGES CXX)

add_library(hw_show STATIC card.cc card_failure.cc newest.cc picture.cc)
target_compile_features(hw_show PUBLIC cxx_std_17)
target_compile_definitions(hw_show PRIVATE NOMINMAX UNICODE _UNICODE)
target_compile_options(hw_show PRIVATE /W4 /WX /EHsc)
target_include_directories(hw_show PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(hw_show PRIVATE d3d11.lib d3dcompiler.lib dxgi.lib)

if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
  # The test compares with how WebRTC's library does it on the processor.
  set(webrtc "$ENV{FLUTTER_WEBRTC_LIBWEBRTC_DIR}")
  add_executable(hw-show-test hw_show_test.cc)
  target_compile_definitions(hw-show-test PRIVATE
    NOMINMAX UNICODE _UNICODE LIB_WEBRTC_API_DLL RTC_DESKTOP_DEVICE)
  target_compile_options(hw-show-test PRIVATE
    /W4 /WX /EHsc /external:W0 /external:I "${webrtc}/include")
  target_link_libraries(hw-show-test PRIVATE
    hw_show d3d11.lib dxgi.lib winmm.lib "${webrtc}/lib/libwebrtc.dll.lib")
  # So that it also runs on a computer without Microsoft's runtime.
  set_target_properties(hw_show hw-show-test PROPERTIES
    MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
  add_custom_command(TARGET hw-show-test POST_BUILD COMMAND
    ${CMAKE_COMMAND} -E copy_if_different "${webrtc}/lib/libwebrtc.dll"
    "$<TARGET_FILE_DIR:hw-show-test>")
endif()
