// What we ask of NVENC, which is the same on Windows and Linux.
#pragma once

#include <cstdint>

#include "nvEncodeAPI.h"

namespace hw_share {

// How many frames' worth of bits one frame may use. More makes the picture sharp sooner after
// it changed completely, but such a frame takes longer to send.
constexpr uint32_t kFramesInBuffer = 6;

// `preset` is from 1 to 5.
inline const GUID& PresetOf(int preset) {
  static const GUID* const kPresets[] = {&NV_ENC_PRESET_P1_GUID, &NV_ENC_PRESET_P2_GUID,
                                         &NV_ENC_PRESET_P3_GUID, &NV_ENC_PRESET_P4_GUID,
                                         &NV_ENC_PRESET_P5_GUID};
  return *kPresets[preset - 1];
}

// Gets NVIDIA's settings for a preset, which Fill() then changes.
inline NVENCSTATUS AskPreset(const NV_ENCODE_API_FUNCTION_LIST& nv, void* encoder, int preset,
                             NV_ENC_CONFIG* config) {
  NV_ENC_PRESET_CONFIG found = {};
  found.version = NV_ENC_PRESET_CONFIG_VER;
  found.presetCfg.version = NV_ENC_CONFIG_VER;
  const NVENCSTATUS status =
      nv.nvEncGetEncodePresetConfigEx(encoder, NV_ENC_CODEC_H264_GUID, PresetOf(preset),
                                      NV_ENC_TUNING_INFO_LOW_LATENCY, &found);
  *config = found.presetCfg;
  return status;
}

inline void SetRate(int kbps, NV_ENC_INITIALIZE_PARAMS* settings, NV_ENC_CONFIG* config) {
  auto& rate = config->rcParams;
  rate.averageBitRate = static_cast<uint32_t>(kbps) * 1000;
  rate.maxBitRate = rate.averageBitRate;
  rate.vbvBufferSize = rate.averageBitRate / settings->frameRateNum * kFramesInBuffer;
  rate.vbvInitialDelay = rate.vbvBufferSize;
}

// `settings` keeps a pointer to `config`.
inline void Fill(int width, int height, int frame_rate, int kbps, int preset,
                 NV_ENC_INITIALIZE_PARAMS* settings, NV_ENC_CONFIG* config) {
  settings->version = NV_ENC_INITIALIZE_PARAMS_VER;
  settings->encodeGUID = NV_ENC_CODEC_H264_GUID;
  settings->presetGUID = PresetOf(preset);
  settings->tuningInfo = NV_ENC_TUNING_INFO_LOW_LATENCY;
  settings->encodeWidth = settings->darWidth = settings->maxEncodeWidth = width;
  settings->encodeHeight = settings->darHeight = settings->maxEncodeHeight = height;
  settings->frameRateNum = frame_rate;
  settings->frameRateDen = 1;
  settings->enablePTD = 1;
  settings->encodeConfig = config;

  // Mostly as NVIDIA recommends for sending games with a low delay.
  config->profileGUID = NV_ENC_H264_PROFILE_HIGH_GUID;
  config->gopLength = NVENC_INFINITE_GOPLENGTH;
  config->frameIntervalP = 1;
  config->rcParams.rateControlMode = NV_ENC_PARAMS_RC_CBR;
  // Looks at a small copy of each picture first. Without this, a quarter of the bits stay
  // unused and text looks much worse. The README has the measurements.
  config->rcParams.multiPass = NV_ENC_TWO_PASS_QUARTER_RESOLUTION;
  // It takes bits from busy parts for smooth ones, and text is busy.
  config->rcParams.enableAQ = 0;
  config->rcParams.enableLookahead = 0;
  config->rcParams.zeroReorderDelay = 1;
  SetRate(kbps, settings, config);
  auto& h264 = config->encodeCodecConfig.h264Config;
  h264.idrPeriod = NVENC_INFINITE_GOPLENGTH;
  h264.repeatSPSPPS = 1;
  h264.useBFramesAsRef = NV_ENC_BFRAME_REF_MODE_DISABLED;
  // What we make of the picture, and what the viewers' side expects.
  auto& about = h264.h264VUIParameters;
  about.videoSignalTypePresentFlag = 1;
  about.videoFormat = NV_ENC_VUI_VIDEO_FORMAT_UNSPECIFIED;
  about.videoFullRangeFlag = 0;
  about.colourDescriptionPresentFlag = 1;
  about.colourPrimaries = NV_ENC_VUI_COLOR_PRIMARIES_BT709;
  about.transferCharacteristics = NV_ENC_VUI_TRANSFER_CHARACTERISTIC_BT709;
  about.colourMatrix = NV_ENC_VUI_MATRIX_COEFFS_SMPTE170M;
}

}  // namespace hw_share
