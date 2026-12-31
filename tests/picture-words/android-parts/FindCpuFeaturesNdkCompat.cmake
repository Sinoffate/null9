# Tesseract asks for this library on every Android, but its code only uses it on 32-bit ARM,
# which we don't build. So an empty one is enough.
if(NOT TARGET CpuFeatures::ndk_compat)
  add_library(CpuFeatures::ndk_compat INTERFACE IMPORTED)
endif()
set(CpuFeaturesNdkCompat_DIR "${CMAKE_CURRENT_LIST_DIR}")
set(CpuFeaturesNdkCompat_FOUND TRUE)
