# Builds the tests only. The share part and our build of the media library use the headers.
cmake_minimum_required(VERSION 3.24)
project(av1_frames LANGUAGES CXX)

set(checks -fsanitize=address,undefined -fno-sanitize-recover=all)
enable_testing()
foreach(name av1_frames av1_steps)
  add_executable(${name}_test ${name}_test.cc)
  target_compile_definitions(${name}_test PRIVATE SAMPLES="${CMAKE_CURRENT_SOURCE_DIR}/samples/")
  target_compile_options(${name}_test PRIVATE -Wall -Wextra -Werror ${checks})
  target_link_options(${name}_test PRIVATE ${checks})
  add_test(NAME ${name} COMMAND ${name}_test)
endforeach()
target_compile_features(av1_frames_test PRIVATE cxx_std_17)
# As WebRTC itself.
target_compile_features(av1_steps_test PRIVATE cxx_std_20)
target_include_directories(av1_steps_test PRIVATE stand_ins)

# Needs clang.
add_executable(av1_frames_fuzz fuzz.cc)
target_compile_features(av1_frames_fuzz PRIVATE cxx_std_17)
target_compile_options(av1_frames_fuzz PRIVATE
  -Wall -Wextra -Werror -fsanitize=fuzzer ${checks})
target_link_options(av1_frames_fuzz PRIVATE -fsanitize=fuzzer ${checks})
