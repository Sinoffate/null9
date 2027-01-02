LOCAL_PATH := $(call my-dir)
include $(CLEAR_VARS)
LOCAL_MODULE := null9_places
LOCAL_SRC_FILES := places.cc
LOCAL_C_INCLUDES := $(LOCAL_PATH)/../../../../../native
LOCAL_CPPFLAGS := -std=c++17 -Wall -Wextra -Werror -fvisibility=hidden
include $(BUILD_SHARED_LIBRARY)
