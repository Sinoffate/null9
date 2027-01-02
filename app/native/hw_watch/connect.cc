// Gives WebRTC the decoder on the graphics card. Compiled into flutter_webrtc's library, and
// only with our own build of WebRTC, which has a place for it. See ../webrtc/README.md.
#include <windows.h>

#include <atomic>
#include <cstdint>
#include <memory>
#include <string>
#include <utility>

#include "card.h"
#include "rtc_video_decoder.h"
#include "shared.h"

namespace {

class CardDecoder : public libwebrtc::RTCVideoDecoder {
 public:
  explicit CardDecoder(std::unique_ptr<hw_watch::Stream> stream) : stream_(std::move(stream)) {}

  Answer Decode(const uint8_t* data, size_t size, Picture* picture) override {
    hw_watch::View view;
    switch (stream_->Decode(data, size, &view)) {
      case hw_watch::Answer::kDone:
        break;
      case hw_watch::Answer::kNeedsKeyFrame:
        return Answer::kNeedsKeyFrame;
      default:
        return Answer::kUseProcessor;
    }
    picture->y = view.y;
    picture->stride_y = view.stride;
    picture->uv = view.uv;
    picture->stride_uv = view.stride;
    picture->width = view.width;
    picture->height = view.height;
    return Answer::kDone;
  }

  void Delete() override { delete this; }

 private:
  const std::unique_ptr<hw_watch::Stream> stream_;
};

// Next to the app, by its whole path, so that nothing elsewhere can take its place.
std::wstring ProgramPath() {
  std::wstring path(32768, L'\0');
  const DWORD length =
      GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
  const size_t end = path.find_last_of(L'\\', length);
  if (length == 0 || length >= path.size() || end == std::wstring::npos) return L"";
  return path.substr(0, end) + L"\\null9-decode.exe";
}

// Only for integration_test/card_decoding_test.dart, on machines without a graphics card.
#ifdef NULL9_DECODE_TEST
constexpr wchar_t kMode[] = L"processor";
#else
constexpr wchar_t kMode[] = L"card";
#endif

libwebrtc::RTCVideoDecoder* MakeDecoder() {
  auto stream = hw_watch::OpenOnCard(ProgramPath(), kMode);
  return stream ? new CardDecoder(std::move(stream)) : nullptr;
}

// Where the card can't, WebRTC goes on with its own decoder, as it does for H.264.
libwebrtc::RTCVideoDecoder* MakeAv1Decoder() {
  auto stream = hw_watch::OpenOnCard(ProgramPath(), hw_watch::kAv1);
  return stream ? new CardDecoder(std::move(stream)) : nullptr;
}

// Whether the program was seen starting for H.265.
std::atomic<bool> has_h265{false};

libwebrtc::RTCVideoDecoder* MakeH265Decoder() {
  auto stream = has_h265 ? hw_watch::OpenOnCard(ProgramPath(), hw_watch::kH265) : nullptr;
  return stream ? new CardDecoder(std::move(stream)) : nullptr;
}

}  // namespace

// lib/call/card_decoding.dart calls this at the start and when somebody uses the switch.
extern "C" __declspec(dllexport) void null9_decode_on_card(int32_t is_allowed) {
  hw_watch::AllowCard(is_allowed != 0);
  // WebRTC only looks at this when a connection begins, and the switch may be used later. So it
  // is always there. The app leaves H.265 out of every connection while it can't be decoded.
  libwebrtc::SetH265DecoderMaker(MakeH265Decoder);
  libwebrtc::SetH264DecoderMaker(is_allowed ? MakeDecoder : nullptr);
  libwebrtc::SetAv1DecoderMaker(is_allowed ? MakeAv1Decoder : nullptr);
}

// Whether the graphics card decodes H.265. There is no other decoder for it, and virus protection
// can block the program, so this starts it once to see. That can take some seconds, so
// lib/call/card_decoding.dart calls it on a thread of its own. It doesn't count as a failure of the
// card, because many cards have H.264 only.
extern "C" __declspec(dllexport) int32_t null9_find_h265() {
  std::string failure;
  has_h265 = hw_watch::StartStream(ProgramPath(), &failure, hw_watch::kH265) != nullptr;
  return has_h265 ? 1 : 0;
}
