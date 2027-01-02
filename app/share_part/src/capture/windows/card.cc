#include "card.h"

#include <combaseapi.h>
#include <d3d11_4.h>
#include <dxgi1_2.h>
#include <timeapi.h>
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
#include "line.h"
#include "part.h"
#include "small_picture.h"
#include "to_nv12.h"

namespace {

using hdr_share::Answer;
using hw_share::Encoder;
using hw_share::Failure;
using hw_share::Part;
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
// How long a picture is encoded again and again after the last change. Each time makes it sharper.
constexpr auto kSharpensFor = std::chrono::milliseconds(500);
// After that, how often. WebRTC only asks for a key frame when it gets a frame, so someone who
// starts to watch waits for this. It is a little less than three turns at 30 in a second.
constexpr auto kSameAgainAfter = std::chrono::milliseconds(95);
// While the encoder is busy, how often to look for a new picture.
constexpr auto kLookEvery = std::chrono::milliseconds(2);
// So much earlier than the next call the waiting ends, because Windows is never exact.
constexpr auto kSpare = std::chrono::milliseconds(1);

// Without this, Windows can wait 15 milliseconds too long.
struct ExactWaits {
  ExactWaits() { timeBeginPeriod(1); }
  ~ExactWaits() { timeEndPeriod(1); }
  ExactWaits(const ExactWaits&) = delete;
  ExactWaits& operator=(const ExactWaits&) = delete;
};

struct Size {
  int width;
  int height;
  bool operator==(const Size& other) const {
    return width == other.width && height == other.height;
  }
};

// A part of a screen of a certain size.
struct Area {
  int left = 0;
  int top = 0;
  Size size = {};
  Size of = {};
  bool operator==(const Area& other) const {
    return left == other.left && top == other.top && size == other.size && of == other.of;
  }
  // Whether it lies in a screen of this size, and belongs to one.
  bool Counts(const Size& screen) const {
    return size.width > 0 && size.height > 0 && of == screen && left >= 0 && top >= 0 &&
           left <= screen.width - size.width && top <= screen.height - size.height;
  }
};

Area AreaOf(const Null9Wanted& wanted) {
  return {wanted.area_left,
          wanted.area_top,
          {wanted.area_width, wanted.area_height},
          {wanted.area_of_width, wanted.area_of_height}};
}

// What to show of the picture or the cover.
Part PartOf(const Null9Wanted& wanted) {
  if (wanted.cover) return {};
  return {wanted.part_left, wanted.part_top, wanted.part_size};
}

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

  void Renew() {
    picture_.Reset();
    whole_.Reset();
    shown_.Reset();
    share_->Renew();
  }

  std::optional<hdr_share::Place> Mouse() const { return share_->Mouse(); }

  Null9State Next(const Null9Wanted& wanted, Null9Take take, void* context) {
    if (source_.window && !IsWindow(reinterpret_cast<HWND>(source_.window))) return kEnded;
    const auto ends = Clock::now() + std::chrono::microseconds(wanted.wait_us) - kSpare;
    bool is_same = false;
    ShowLine(wanted);
    // There may be no picture this time.
    is_key_due_ |= wanted.key_frame;
    is_light_key_due_ |= wanted.light_key_frame;
    if (!wanted.cover || !is_on_card_) {
      // It would keep its memory on the graphics card.
      cover_.reset();
      shown_.Reset();
    }
    Answer answer;
    if (is_on_card_) {
      answer = Look(wanted, context);
      // What is behind the cover changes nothing.
      if (answer == Answer::kSame && picture_ && !wanted.cover && !MustEncode(wanted)) {
        answer = WaitForNew(wanted, ends, take, context);
      }
      // The encoder can have failed for good meanwhile.
      const bool has_picture = whole_ && (answer == Answer::kNew || answer == Answer::kSame);
      if (has_picture && !picture_) {
        Withhold(whole_size_, take, context);
      }
      // The cover keeps the size that went out last.
      if (is_on_card_ && has_picture && (picture_ || (wanted.cover && size_.width > 0))) {
        shown_ = wanted.cover ? Cover(wanted) : picture_;
        // Without the cover, there is no picture. The screen must not take its place.
        if (shown_) {
          is_changed_ |= answer == Answer::kNew && !wanted.cover;
          if (MustEncode(wanted) || MayEncodeAgain()) {
            Encode(wanted);
          } else {
            is_same = true;
          }
          Collect(ends, take, context);
        }
      } else {
        shown_.Reset();
      }
      if (is_on_card_ && has_picture) Shrink(wanted, take, context);
    } else {
      bool was_asked = false;
      const auto give = [&](const hdr_share::Planes& planes) {
        was_asked = true;
        if (!MayShow(wanted, context)) {
          Withhold({planes.width, planes.height}, take, context);
          return;
        }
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
      if (!was_asked) MayShow(wanted, context);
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
    return is_same ? kSameAsBefore : kGoesOn;
  }

 private:
  // What a picture shows, for all from this time on.
  struct Shows {
    int64_t since;
    uint64_t turn;
    bool is_cover;
  };

  // An encoder that runs, and what it makes.
  struct Running {
    Running(std::unique_ptr<Encoder> opened, const hw_share::Wanted& wanted)
        : encoder(std::move(opened)), makes(wanted), since(Clock::now()) {}

    // Goes on with this. False if that takes a new encoder.
    bool GoesOn(const hw_share::Wanted& wanted) {
      if (wanted.width != makes.width || wanted.height != makes.height ||
          wanted.frame_rate != makes.frame_rate || wanted.format != makes.format) {
        return false;
      }
      const double change = static_cast<double>(wanted.kbps) / makes.kbps;
      // The estimate of the connection moves a little all the time.
      if (change > 0.95 && change < 1.05) return true;
      if (encoder->SetBitrate(wanted.kbps)) {
        makes.kbps = wanted.kbps;
        return true;
      }
      return (change > 0.75 && change < 1.5) || Clock::now() - since < kSameBitrateFor;
    }

    std::unique_ptr<Encoder> encoder;
    hw_share::Wanted makes;
    Clock::time_point since;
    // Only for the pictures that this encoder got. The first is about the oldest frame in it.
    std::deque<Shows> shows;
    // Nobody can use anything of a new encoder before its first key frame.
    bool is_key_due = true;
    // How many pictures went in and did not come out yet.
    int pending = 0;
  };

  struct OnCardCover {
    uint64_t turn;
    Size size;
    ComPtr<ID3D11ShaderResourceView> picture;
  };

  // Takes the newest picture, if there is one.
  Answer Look(const Null9Wanted& wanted, void* context) {
    const Answer answer = share_->NextOnCard([this](const hdr_share::OnCard& picture) {
      whole_size_ = {picture.width, picture.height};
      whole_ = picture.picture;
      if (device_.Get() != picture.device) {
        Close();
        to_nv12_.reset();
        small_.reset();
        cover_.reset();
        cut_.Reset();
        device_ = picture.device;
      }
    });
    is_hidden_ = !MayShow(wanted, context);
    Cut(wanted, answer == Answer::kNew);
    return answer;
  }

  static void Withhold(Size screen, Null9Take take, void* context) {
    Null9Picture withheld = {};
    withheld.encoder = kWithheld;
    withheld.width = screen.width;
    withheld.height = screen.height;
    take(context, &withheld);
  }

  // Whether what was captured until now may go out.
  bool MayShow(const Null9Wanted& wanted, void* context) const {
    if (!wanted.may_show) return true;
    const auto lies = share_->Lies();
    if (!lies) return wanted.may_show(context, nullptr);
    const int32_t edges[] = {lies->left, lies->top, lies->right, lies->bottom};
    return wanted.may_show(context, edges);
  }

  // Draws a line on the screen around what may go out.
  void ShowLine(const Null9Wanted& wanted) {
    // A window moves, and the app offers no part of one on Windows.
    if (source_.window || !wanted.is_in_part) return;
    const Area area = AreaOf(wanted);
    const auto lies = share_->Lies();
    // As for the picture. On a screen of another size it would be around something else.
    if (!lies || !area.Counts({lies->right - lies->left, lies->bottom - lies->top})) {
      if (line_) line_->Hide();
      return;
    }
    if (!line_) line_ = std::make_unique<Line>();
    const RECT screen = {lies->left, lies->top, lies->right, lies->bottom};
    const LONG left = lies->left + area.left;
    const LONG top = lies->top + area.top;
    line_->Show({left, top, left + area.size.width, top + area.size.height}, screen);
  }

  // Sets what may go out of the last picture. Nothing outside the area gets into any other step.
  void Cut(const Null9Wanted& wanted, bool is_new) {
    if (is_hidden_) {
      picture_.Reset();
      // The cover has the size that the picture would have.
      if (!wanted.is_in_part) {
        size_ = whole_size_;
      } else if (const Area area = AreaOf(wanted); area.Counts(whole_size_)) {
        size_ = area.size;
      }
      return;
    }
    if (!wanted.is_in_part) {
      picture_ = whole_;
      size_ = whole_size_;
      return;
    }
    const Area area = AreaOf(wanted);
    if (!is_new && picture_ && area == area_) return;
    picture_.Reset();
    if (!whole_ || !area.Counts(whole_size_)) return;
    ComPtr<ID3D11Resource> from;
    whole_->GetResource(&from);
    ComPtr<ID3D11Texture2D> whole;
    if (FAILED(from.As(&whole))) return;
    D3D11_TEXTURE2D_DESC about = {};
    whole->GetDesc(&about);
    // Nothing may be read or written beyond its edge.
    if (static_cast<int>(about.Width) < whole_size_.width ||
        static_cast<int>(about.Height) < whole_size_.height) {
      return;
    }
    D3D11_TEXTURE2D_DESC before = {};
    if (cut_) cut_->GetDesc(&before);
    about.Width = area.size.width;
    about.Height = area.size.height;
    if (before.Width != about.Width || before.Height != about.Height ||
        before.Format != about.Format) {
      about.MipLevels = about.ArraySize = 1;
      about.SampleDesc = {1, 0};
      about.Usage = D3D11_USAGE_DEFAULT;
      about.BindFlags = D3D11_BIND_SHADER_RESOURCE;
      about.CPUAccessFlags = about.MiscFlags = 0;
      if (FAILED(device_->CreateTexture2D(&about, nullptr, cut_.ReleaseAndGetAddressOf()))) return;
    }
    D3D11_SHADER_RESOURCE_VIEW_DESC view = {};
    whole_->GetDesc(&view);
    ComPtr<ID3D11ShaderResourceView> picture;
    if (FAILED(device_->CreateShaderResourceView(cut_.Get(), &view, &picture))) return;
    const D3D11_BOX box = {static_cast<UINT>(area.left),
                           static_cast<UINT>(area.top),
                           0,
                           static_cast<UINT>(area.left + area.size.width),
                           static_cast<UINT>(area.top + area.size.height),
                           1};
    ComPtr<ID3D11DeviceContext> context;
    device_->GetImmediateContext(&context);
    context->CopySubresourceRegion(cut_.Get(), 0, 0, 0, 0, whole.Get(), 0, &box);
    picture_ = picture;
    size_ = area.size;
    is_changed_ |= !(area == area_);
    area_ = area;
  }

  // Waits for a new picture, and gives what the encoder has done meanwhile.
  Answer WaitForNew(const Null9Wanted& wanted, Clock::time_point ends, Null9Take take,
                    void* context) {
    for (;;) {
      const auto left =
          std::chrono::duration_cast<std::chrono::microseconds>(ends - Clock::now());
      if (left < std::chrono::milliseconds(1)) return Answer::kSame;
      if (sharp_->pending > 0) {
        Collect(std::min(ends, Clock::now() + kLookEvery), take, context);
        // It failed, and has to begin anew.
        if (!sharp_) return Answer::kSame;
        if (!share_->WaitForNew({})) continue;
      } else if (!share_->WaitForNew(left)) {
        return Answer::kSame;
      }
      const Answer answer = Look(wanted, context);
      if (answer != Answer::kSame || !sharp_) return answer;
    }
  }

  // Whether what is shown now has to go into the encoder at once.
  bool MustEncode(const Null9Wanted& wanted) const {
    return !sharp_ || is_changed_ || is_key_due_ || (is_light_key_due_ && !has_no_light_) ||
           turn_ != wanted.turn || is_covered_ != (wanted.cover != nullptr) ||
           !(part_ == PartOf(wanted));
  }

  // Whether it is worth it although nothing changed.
  bool MayEncodeAgain() const {
    const auto now = Clock::now();
    return now - changed_ < kSharpensFor || now - encoded_ >= kSameAgainAfter;
  }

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
      const bool is_whole = wanted.small_is_whole;
      const auto& from = is_whole ? whole_ : shown_;
      if (!from) return;
      const Size size = is_whole ? whole_size_ : size_;
      small_->Begin(from.Get(), size.width, size.height, wanted.small_width, wanted.small_height,
                    is_whole ? Part{} : PartOf(wanted));
    } catch (const Failure&) {
      small_.reset();
      small_failed_ = true;
    }
  }

  void Encode(const Null9Wanted& wanted) {
    try {
      if (!Prepare(wanted)) {
        // There is none that works, so the processor has to do it from now on.
        is_on_card_ = false;
        return;
      }
      const auto now = Clock::now();
      const int64_t time =
          std::chrono::duration_cast<std::chrono::microseconds>(now.time_since_epoch()).count();
      const bool is_covered = wanted.cover != nullptr;
      const Part part = PartOf(wanted);
      if (is_changed_ || turn_ != wanted.turn || is_covered_ != is_covered || !(part_ == part)) {
        changed_ = now;
      }
      const bool was_sent = Send(*sharp_, wanted, time);
      if (was_sent) {
        encoded_ = now;
        turn_ = wanted.turn;
        is_covered_ = is_covered;
        part_ = part;
        is_changed_ = false;
      }
      OnLight([&] {
        PrepareLight(wanted);
        if (light_ && was_sent) Send(*light_, wanted, time);
      });
    } catch (const Failure&) {
      Failed();
    } catch (const winrt::hresult_error&) {
      Failed();
    }
  }

  // Gives each frame as soon as the encoder has done it, until nothing is left in there. Some
  // encoders keep one until they get the next picture, so this waits no longer than until `ends`.
  void Collect(Clock::time_point ends, Null9Take take, void* context) {
    if (!sharp_) return;
    try {
      hw_share::Frame frame;
      while (sharp_->pending > 0) {
        const auto left =
            std::chrono::duration_cast<std::chrono::microseconds>(ends - Clock::now());
        if (!sharp_->encoder->Take(&frame, std::max(left, std::chrono::microseconds(0)))) break;
        --sharp_->pending;
        // First, because it goes out together with the larger one.
        OnLight([&] {
          hw_share::Frame light_frame;
          while (light_ && light_->encoder->Take(&light_frame, {})) {
            Give(*light_, light_frame, true, take, context);
          }
        });
        Give(*sharp_, frame, false, take, context);
      }
    } catch (const Failure&) {
      Failed();
    } catch (const winrt::hresult_error&) {
      Failed();
    }
  }

  // Does something for the smaller size. If that fails, the larger one goes on alone.
  template <typename Work>
  void OnLight(const Work& work) {
    try {
      work();
      return;
    } catch (const Failure&) {
    } catch (const winrt::hresult_error&) {
    }
    light_.reset();
    has_no_light_ = true;
  }

  // Encodes what is shown now. False if the encoder can't keep up.
  bool Send(Running& running, const Null9Wanted& wanted, int64_t time) {
    ID3D11Texture2D* const target = running.encoder->Target();
    if (!target) return false;
    to_nv12_->Convert(shown_.Get(), target, running.makes.width, running.makes.height,
                      PartOf(wanted));
    const bool is_cover = wanted.cover != nullptr;
    auto& shows = running.shows;
    if (shows.empty() || shows.back().turn != wanted.turn || shows.back().is_cover != is_cover) {
      shows.push_back({time, wanted.turn, is_cover});
    }
    running.encoder->Send(time, running.is_key_due);
    ++running.pending;
    running.is_key_due = false;
    return true;
  }

  void Give(Running& running, const hw_share::Frame& frame, bool is_light, Null9Take take,
            void* context) {
    Null9Picture picture = {};
    picture.encoder = which_;
    picture.width = size_.width;
    picture.height = size_.height;
    picture.time = frame.time_us;
    picture.data = frame.data.data();
    picture.length = frame.data.size();
    picture.format = format_;
    picture.encoded_width = running.makes.width;
    picture.encoded_height = running.makes.height;
    // Frames come out in order, and some long after their picture went in.
    auto& shows = running.shows;
    while (shows.size() > 1 && shows[1].since <= frame.time_us) shows.pop_front();
    picture.turn = shows.front().turn;
    picture.is_cover = shows.front().is_cover;
    picture.is_light = is_light;
    take(context, &picture);
  }

  void Close() {
    light_.reset();
    sharp_.reset();
  }

  void Failed() {
    Close();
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
    const hw_share::Wanted makes = {size.width, size.height, wanted.frame_rate, wanted.kbps,
                                    FormatOf(format)};
    const bool is_key_due = std::exchange(is_key_due_, false);
    if (sharp_ && sharp_->GoesOn(makes)) {
      sharp_->is_key_due |= is_key_due;
      return true;
    }
    // Some cards have room for few at once.
    Close();
    if (!to_nv12_) to_nv12_ = std::make_unique<hw_share::ToNv12>(device_.Get());
    if (format != format_) failures_ = 0;
    if (Find(format, makes)) return true;
    if (format == kH264) return false;
    // It would only look again for every change of the size.
    is_ruled_out_[format] = true;
    return Find(kH264, makes);
  }

  // Opens an encoder that makes this. False if there is none.
  bool Find(Null9Format format, hw_share::Wanted makes) {
    format_ = format;
    makes.format = FormatOf(format);
    // NVENC comes first, unless the person chose otherwise.
    const Null9Encoder first = source_.encoder == kOtherCard ? kOtherCard : kNvenc;
    const Null9Encoder second = first == kNvenc ? kOtherCard : kNvenc;
    for (const Null9Encoder which : {first, second}) {
      if (auto encoder = Open(which, device_.Get(), makes, source_.preset)) {
        sharp_.emplace(std::move(encoder), makes);
        which_ = which;
        return true;
      }
    }
    return false;
  }

  // Makes sure that there is an encoder for the smaller size, if one is wanted and the card can do
  // both.
  void PrepareLight(const Null9Wanted& wanted) {
    const bool is_key_due = std::exchange(is_light_key_due_, false);
    if (wanted.light_height <= 0 || has_no_light_) {
      light_.reset();
      return;
    }
    const Size size = Fit(size_.width, size_.height, wanted.light_height);
    const hw_share::Wanted makes = {size.width, size.height, wanted.frame_rate, wanted.light_kbps,
                                    FormatOf(format_)};
    if (light_ && light_->GoesOn(makes)) {
      light_->is_key_due |= is_key_due;
      return;
    }
    light_.reset();
    if (auto encoder = Open(which_, device_.Get(), makes, source_.preset)) {
      light_.emplace(std::move(encoder), makes);
    } else {
      has_no_light_ = true;
    }
  }

  const ExactWaits exact_waits_;
  const Null9Source source_;
  std::unique_ptr<hdr_share::HdrShare> share_;
  std::optional<Clock::time_point> failing_since_;

  bool is_on_card_;
  int failures_ = 0;
  // The last picture that was captured, and the card that it is on.
  ComPtr<ID3D11Device> device_;
  ComPtr<ID3D11ShaderResourceView> whole_;
  Size whole_size_ = {};
  // An app that covers the screen may be in it.
  bool is_hidden_ = false;
  // What may go out of that, if anything may, and the size of what did last.
  ComPtr<ID3D11ShaderResourceView> picture_;
  Size size_ = {};
  // The copy of only this part, for a share in part.
  ComPtr<ID3D11Texture2D> cut_;
  Area area_;
  std::unique_ptr<Line> line_;
  // That picture or the cover, whichever goes out now.
  ComPtr<ID3D11ShaderResourceView> shown_;
  std::optional<OnCardCover> cover_;
  // Whether a captured picture did not go into the encoder yet.
  bool is_changed_ = false;
  // What went in last, when it did, and when it was last something new.
  uint64_t turn_ = 0;
  bool is_covered_ = false;
  Part part_;
  Clock::time_point encoded_{};
  Clock::time_point changed_{};

  std::unique_ptr<hw_share::SmallPicture> small_;
  bool small_failed_ = false;

  std::unique_ptr<hw_share::ToNv12> to_nv12_;
  std::optional<Running> sharp_;
  // The smaller of two sizes. The larger one never waits for it, or ends with it.
  std::optional<Running> light_;
  // Set once the card can't do both.
  bool has_no_light_ = false;
  // Wanted since the last picture.
  bool is_key_due_ = false;
  bool is_light_key_due_ = false;
  // What encodes, and as what. It is the same for both.
  Null9Encoder which_ = kProcessor;
  Null9Format format_ = kH264;
  // The formats that did not work, by their number. H.264 takes their place.
  bool is_ruled_out_[3] = {};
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

void null9_capture_renew(Null9Capture* capture) {
  capture->Renew();
}

bool null9_capture_mouse(const Null9Capture* capture, double* across, double* down) {
  try {
    const auto place = capture->Mouse();
    if (!place) return false;
    *across = place->across;
    *down = place->down;
    return true;
  } catch (...) {
    return false;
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
