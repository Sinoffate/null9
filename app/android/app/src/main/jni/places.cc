// What PlacedVoices.kt calls.
#include <jni.h>

#include <cmath>

#include "placed_voice.h"

namespace {

null9::PlacedVoice* VoiceAt(jlong voice) {
  return reinterpret_cast<null9::PlacedVoice*>(voice);
}

jlong Make(JNIEnv*, jobject) {
  return reinterpret_cast<jlong>(new null9::PlacedVoice());
}

void Free(JNIEnv*, jobject, jlong voice) {
  delete VoiceAt(voice);
}

void Place(JNIEnv*, jobject, jlong voice, jfloat degrees) {
  if (std::isnan(degrees))
    VoiceAt(voice)->Stop();
  else
    VoiceAt(voice)->Place(degrees);
}

void Change(JNIEnv* env, jobject, jlong voice, jobject sound, jint frames,
            jint rate) {
  void* data = env->GetDirectBufferAddress(sound);
  // Two channels of 16 bits.
  if (data == nullptr || frames <= 0 ||
      env->GetDirectBufferCapacity(sound) < jlong{4} * frames)
    return;
  VoiceAt(voice)->Change(static_cast<int16_t*>(data), frames, rate);
}

}  // namespace

extern "C" JNIEXPORT jint JNI_OnLoad(JavaVM* vm, void*) {
  JNIEnv* env = nullptr;
  if (vm->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6) != JNI_OK)
    return JNI_ERR;
  const jclass sink = env->FindClass("io/github/sinoffate/null9/PlacedSink");
  const JNINativeMethod methods[] = {
      {"make", "()J", reinterpret_cast<void*>(Make)},
      {"free", "(J)V", reinterpret_cast<void*>(Free)},
      {"place", "(JF)V", reinterpret_cast<void*>(Place)},
      {"change", "(JLjava/nio/ByteBuffer;II)V",
       reinterpret_cast<void*>(Change)},
  };
  if (sink == nullptr || env->RegisterNatives(sink, methods, 4) != JNI_OK)
    return JNI_ERR;
  return JNI_VERSION_1_6;
}
