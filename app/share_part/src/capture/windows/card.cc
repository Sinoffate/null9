#include "card.h"

#include <combaseapi.h>
#include <d3d11_4.h>
#include <dxgi1_2.h>
#include <winrt/base.h>
#include <wrl/client.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <deque>
#include <memory>
#include <optional>
#include <utility>

#include "encoder.h"
#include "hdr_share.h"
#include "small_picture.h"
#include "to_nv12.h"

namespace {

using hdr_share::Answer;
using hw_share::Encoder;
using hw_share::Failure;
using Microsoft::WRL::ComPtr;
using Clock = std::chrono::steady_clock;

// The largest picture that every encoder takes, whichever way it lies.
constexpr double kLongest = 4096;
constexpr double kMostPixels = 4096.0 * 2304;
// How long there may be no way to capture before the share ends.
constexpr auto kPatience = std::chrono::seconds(4);
// How often the encoder may fail before the processor takes over for good.
constexpr int kMostFailures = 2;
// An encoder that can't change its bitrate has to start again, but not all the time.
constexpr auto kSameBitrateFor = std::chrono::seconds(3);

struct Size {
  int width;
  int height;
  bool operator==(const Size& other) const {
    return width == other.width && height == other.height;
  }
};

// The size to encode, which keeps the shape. `height` is the most lines, or 0.
Size Fit(int width, int height, int most_lines) {
  double scale = 1;
  if (most_lines > 0) scale = std::min(scale, static_cast<double>(most_lines) / height);
  scale = std::min(scale, kLongest / std::max(width, height));
  scale = std::min(scale, std::sqrt(kMostPixels / width / height));
  const auto even = [scale](int length) {
    return std::max(2, static_cast<int>(length * scale + 0.5) & ~1);
  };
  return {even(width), even(height)};
}

hw_share::Format FormatOf(Null9Format format) {
  switch (format) {
    case kH265:
      return hw_share::Format::kH265;
    case kAv1:
      return hw_share::Format::kAv1;
    default:
      return hw_share::Format::kH264;
  }
}

std::unique_ptr<Encoder> Open(Null9Encoder which, ID3D11Device* device,
                              const hw_share::Wanted& wanted, int preset) {
  Failure failure = {};
  if (which == kNvenc) {
    preset = std::clamp(preset, hw_share::kFastestPreset, hw_share::kBestPreset);
    return hw_share::OpenNvenc(device, wanted, preset, &failure);
  }
  auto encoder = hw_share::OpenMediaFoundation(device, wanted, &failure);
#ifdef NULL9_TEST_ENCODER
  if (!encoder && wanted.format == hw_share::Format::kH264) {
    encoder = hw_share::OpenOnProcessor(device, wanted);
  }
#endif
  return encoder;
}

}  // namespace

struct Null9Capture {
 public:
  explicit Null9Capture(const Null9Source& source) : source_(source) {
    hdr_share::Options options;
    options.with_cursor = source.with_cursor;
    options.on_every_screen = true;
    options.frame_rate = source.frame_rate;
    share_ = source.window ? hdr_share::ForWindow(source.window, options)
                           : hdr_share::ForScreen(source.screen, options);
    is_on_card_ = source.encoder != kProcessor;
  }

  Null9State Next(const Null9Wanted& wanted, Null9Take take, void* context) {
    if (source_.window && !IsWindow(reinterpret_cast<HWND>(source_.window))) return kEnded;
    is_key_due_ |= wanted.key_frame;
    if (!wanted.cover || !is_on_card_) {
      // It would keep its memory on the graphics card.
      cover_.reset();
      shown_.Reset();
    }
    Answer answer;
    if (is_on_card_) {
      answer = share_->NextOnCard([this](const hdr_share::OnCard& picture) {
        size_ = {picture.width, picture.height};
        picture_ = picture.picture;
        if (device_.Get() != picture.device) {
          encoder_.reset();
          to_nv12_.reset();
          small_.reset();
          cover_.reset();
          device_ = picture.device;
        }
      });
      if ((answer == Answer::kNew || answer == Answer::kSame) && picture_) {
        shown_ = wanted.cover ? Cover(wanted) : picture_;
        // Without the cover, there is no picture. The screen must not take its place.
        if (shown_) {
          Encode(wanted, take, context);
          if (is_on_card_) Shrink(wanted, take, context);
        }
      }
    } else {
      const auto give = [&](const hdr_share::Planes& planes) {
        Null9Picture picture = {};
        picture.encoder = kProcessor;
        picture.width = planes.width;
        picture.height = planes.height;
        picture.planes[0] = planes.y;
        picture.planes[1] = planes.u;
        picture.planes[2] = planes.v;
        picture.strides[0] = planes.y_stride;
        picture.strides[1] = planes.u_stride;
        picture.strides[2] = planes.v_stride;
        take(context, &picture);
      };
      answer = share_->Next(give);
      // Someone who starts to watch now needs a picture too, even if nothing moves.
      if (answer == Answer::kSame) share_->Again(give);
    }
    // Starting can take seconds, which must not count as failing: it is tried again first.
    const auto now = Clock::now();
    if (answer != Answer::kUseOrdinary) {
      failing_since_.reset();
    } else if (!failing_since_) {
      failing_since_ = now;
    } else if (now - *failing_since_ > kPatience) {
      return kEnded;
    }
    return kGoesOn;
  }

 private:
  // What a picture shows, for all from this time on.
  struct Shows {
    int64_t since;
    uint64_t turn;
    bool is_cover;
  };
  struct OnCardCover {
    uint64_t turn;
    Size size;
    ComPtr<ID3D11ShaderResourceView> picture;
  };

  // Brings the cover to the graphics card, if it is not there yet. Null if that does not work.
  ComPtr<ID3D11ShaderResourceView> Cover(const Null9Wanted& wanted) {
#ifdef NULL9_TEST_ENCODER
    // As if a game had filled the memory of the graphics card.
    if (GetEnvironmentVariableW(L"DRAWS_NO_COVER", nullptr, 0) > 0) return nullptr;
#endif
    const Size size = {wanted.cover_width, wanted.cover_height};
    if (!cover_ || cover_->turn != wanted.turn || !(cover_->size == size)) {
      cover_.reset();
      const CD3D11_TEXTURE2D_DESC about(DXGI_FORMAT_B8G8R8A8_UNORM, size.width, size.height, 1, 1,
                                        D3D11_BIND_SHADER_RESOURCE, D3D11_USAGE_IMMUTABLE);
      D3D11_SUBRESOURCE_DATA data = {};
      data.pSysMem = wanted.cover;
      data.SysMemPitch = size.width * 4;
      ComPtr<ID3D11Texture2D> texture;
      OnCardCover cover = {wanted.turn, size, nullptr};
      if (FAILED(device_->CreateTexture2D(&about, &data, &texture)) ||
          FAILED(device_->CreateShaderResourceView(texture.Get(), nullptr, &cover.picture))) {
        return nullptr;
      }
      cover_ = std::move(cover);
    }
    return cover_->picture;
  }

  // Gives the last small picture, and begins the next one if it is wanted. If that does not work,
  // the share goes on without them.
  void Shrink(const Null9Wanted& wanted, Null9Take take, void* context) {
    if (small_failed_) return;
    try {
      if (small_) {
        small_->Take([&](const uint8_t* pixels, int stride, int width, int height) {
          Null9Picture picture = {};
          picture.encoder = kSmall;
          picture.width = width;
          picture.height = height;
          picture.planes[0] = pixels;
          picture.strides[0] = stride;
          take(context, &picture);
        });
      }
      if (wanted.small_width <= 0 || wanted.small_height <= 0) return;
      if (!small_) small_ = std::make_unique<hw_share::SmallPicture>(device_.Get());
      small_->Begin(shown_.Get(), size_.width, size_.height, wanted.small_width,
                    wanted.small_height);
    } catch (const Failure&) {
      small_.reset();
      small_failed_ = true;
    }
  }

  void Encode(const Null9Wanted& wanted, Null9Take take, void* context) {
    try {
      if (!Prepare(wanted)) {
        // There is none that works, so the processor has to do it from now on.
        is_on_card_ = false;
        return;
      }
      if (ID3D11Texture2D* const target = encoder_->Target()) {
        to_nv12_->Convert(shown_.Get(), target, encoded_.width, encoded_.height);
        const int64_t time = std::chrono::duration_cast<std::chrono::microseconds>(
                                 Clock::now().time_since_epoch())
                                 .count();
        const bool is_cover = wanted.cover != nullptr;
        if (shows_.empty() || shows_.back().turn != wanted.turn ||
            shows_.back().is_cover != is_cover) {
          shows_.push_back({time, wanted.turn, is_cover});
        }
        encoder_->Send(time, is_key_due_);
        is_key_due_ = false;
      }
      // Most encoders are done long before the next picture. Waiting here saves the time
      // until then.
      std::chrono::microseconds patience(1'000'000 / wanted.frame_rate / 2);
      hw_share::Frame frame;
      while (encoder_->Take(&frame, patience)) {
        Null9Picture picture = {};
        picture.encoder = which_;
        picture.width = size_.width;
        picture.height = size_.height;
        picture.time = frame.time_us;
        picture.data = frame.data.data();
        picture.length = frame.data.size();
        picture.format = format_;
        picture.encoded_width = encoded_.width;
        picture.encoded_height = encoded_.height;
        // Frames come out in order, and some long after their picture went in.
        while (shows_.size() > 1 && shows_[1].since <= frame.time_us) shows_.pop_front();
        picture.turn = shows_.front().turn;
        picture.is_cover = shows_.front().is_cover;
        take(context, &picture);
        patience = {};
      }
    } catch (const Failure&) {
      Failed();
    } catch (const winrt::hresult_error&) {
      Failed();
    }
  }

  void Failed() {
    encoder_.reset();
    to_nv12_.reset();
    if (++failures_ == kMostFailures && format_ != kH264) {
      is_ruled_out_[format_] = true;
      failures_ = 0;
    }
    is_on_card_ = failures_ < kMostFailures;
  }

  // Makes sure that there is an encoder for this. False if none works.
  bool Prepare(const Null9Wanted& wanted) {
    const Size size = Fit(size_.width, size_.height, wanted.height);
    const Null9Format format = is_ruled_out_[wanted.format] ? kH264 : wanted.format;
    const auto now = Clock::now();
    if (encoder_ && size == encoded_ && wanted.frame_rate == frame_rate_ && format == format_) {
      const double change = static_cast<double>(wanted.kbps) / kbps_;
      // The estimate of the connection moves a little all the time.
      if (change > 0.95 && change < 1.05) return true;
      if (encoder_->SetBitrate(wanted.kbps)) {
        kbps_ = wanted.kbps;
        return true;
      }
      if ((change > 0.75 && change < 1.5) || now - opened_ < kSameBitrateFor) return true;
    }
    encoder_.reset();
    shows_.clear();
    if (!to_nv12_) to_nv12_ = std::make_unique<hw_share::ToNv12>(device_.Get());
    encoded_ = size;
    frame_rate_ = wanted.frame_rate;
    kbps_ = wanted.kbps;
    opened_ = now;
    if (format != format_) failures_ = 0;
    if (Find(format)) return true;
    if (format == kH264) return false;
    // It would only look again for every change of the size.
    is_ruled_out_[format] = true;
    return Find(kH264);
  }

  // Opens an encoder that makes this. False if there is none.
  bool Find(Null9Format format) {
    format_ = format;
    // NVENC comes first, unless the person chose otherwise.
    const Null9Encoder first = source_.encoder == kOtherCard ? kOtherCard : kNvenc;
    const Null9Encoder second = first == kNvenc ? kOtherCard : kNvenc;
    for (const Null9Encoder which : {first, second}) {
      encoder_ = Open(which, device_.Get(),
                      {encoded_.width, encoded_.height, frame_rate_, kbps_, FormatOf(format)},
                      source_.preset);
      if (encoder_) {
        which_ = which;
        // Nobody can use anything of a new encoder before its first key frame.
        is_key_due_ = true;
        return true;
      }
    }
    return false;
  }

  const Null9Source source_;
  std::unique_ptr<hdr_share::HdrShare> share_;
  std::optional<Clock::time_point> failing_since_;

  bool is_on_card_;
  int failures_ = 0;
  // The last picture that was captured, and the card that it is on.
  ComPtr<ID3D11Device> device_;
  ComPtr<ID3D11ShaderResourceView> picture_;
  Size size_ = {};
  // That picture or the cover, whichever goes out now.
  ComPtr<ID3D11ShaderResourceView> shown_;
  std::optional<OnCardCover> cover_;

  std::unique_ptr<hw_share::SmallPicture> small_;
  bool small_failed_ = false;

  std::unique_ptr<hw_share::ToNv12> to_nv12_;
  std::unique_ptr<Encoder> encoder_;
  // Only for the pictures that this encoder got. The first is about the oldest frame in it.
  std::deque<Shows> shows_;
  Null9Encoder which_ = kProcessor;
  Null9Format format_ = kH264;
  // The formats that did not work, by their number. H.264 takes their place.
  bool is_ruled_out_[3] = {};
  Size encoded_ = {};
  int frame_rate_ = 0;
  int kbps_ = 0;
  Clock::time_point opened_;
  bool is_key_due_ = false;
};

// No exception may leave these functions, because Rust can't catch it.

Null9Capture* null9_capture_open(const Null9Source* source) {
  try {
    return new Null9Capture(*source);
  } catch (...) {
    return nullptr;
  }
}

Null9State null9_capture_next(Null9Capture* capture, const Null9Wanted* wanted, Null9Take take,
                              void* context) {
  try {
    return capture->Next(*wanted, take, context);
  } catch (...) {
    return kEnded;
  }
}

void null9_capture_close(Null9Capture* capture) { delete capture; }

bool null9_encoder_works(Null9Encoder encoder, Null9Format format) {
  try {
    // Media Foundation needs it, and only a capture sets it up otherwise.
    CO_MTA_USAGE_COOKIE cookie;
    if (FAILED(CoIncrementMTAUsage(&cookie))) return false;
    ComPtr<IDXGIFactory1> factory;
    if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return false;
    ComPtr<IDXGIAdapter1> adapter;
    for (UINT i = 0; SUCCEEDED(factory->EnumAdapters1(i, adapter.ReleaseAndGetAddressOf())); i++) {
      ComPtr<ID3D11Device> device;
      ComPtr<ID3D11Multithread> threads;
      if (FAILED(D3D11CreateDevice(adapter.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr,
                                   D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0,
                                   D3D11_SDK_VERSION, &device, nullptr, nullptr)) ||
          FAILED(device.As(&threads))) {
        continue;
      }
      threads->SetMultithreadProtected(TRUE);
      if (Open(encoder, device.Get(), {1920, 1080, 60, 8000, FormatOf(format)},
               hw_share::kBestPreset)) {
        return true;
      }
    }
  } catch (...) {
    // A driver that can't even be asked is of no use.
  }
  return false;
}
