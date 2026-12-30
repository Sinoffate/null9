// The encoders that the drivers of AMD and Intel offer through VA-API, a library that most
// desktops have.
#include <dlfcn.h>
#include <fcntl.h>
#include <unistd.h>
#include <va/va.h>
#include <va/va_drm.h>
#include <va/va_enc_h264.h>

#include <algorithm>
#include <array>
#include <cerrno>
#include <cstring>
#include <thread>
#include <utility>

#include "encoder.h"
#include "h264_headers.h"

namespace hw_share {

namespace {

using Clock = std::chrono::steady_clock;

// How many pictures may be in the encoder at once.
constexpr int kPictures = 4;
// Each frame is made from the one before it, so one more than that is in use.
constexpr int kReferences = kPictures + 1;
// How long one picture may take before we give up on the encoder.
constexpr auto kLongest = std::chrono::seconds(2);
// Some drivers can't say that a frame is done before someone waits for it.
constexpr auto kWaitAfter = std::chrono::milliseconds(100);
constexpr auto kLookEvery = std::chrono::microseconds(500);
// Nothing here makes key frames by itself. Drivers only plan the bitrate with this.
constexpr uint32_t kFramesInGroup = 2048;
// Milliseconds' worth of bits that the frames may borrow, as with NVENC at 60 a second.
constexpr uint32_t kBufferMs = 100;

void Check(VAStatus status, const char* where) {
  if (status != VA_STATUS_SUCCESS) throw Failure{static_cast<int>(status), where};
}

// The functions of the library, which is only loaded when someone shares.
struct Va {
#define NULL9_VA(name) decltype(&va##name) name;
#define NULL9_VA_FUNCTIONS(each)                                                             \
  each(Initialize) each(Terminate) each(SetErrorCallback) each(SetInfoCallback)              \
  each(MaxNumEntrypoints) each(QueryConfigEntrypoints) each(GetConfigAttributes)             \
  each(CreateConfig) each(DestroyConfig) each(CreateSurfaces) each(DestroySurfaces)          \
  each(CreateContext) each(DestroyContext) each(CreateBuffer) each(DestroyBuffer)            \
  each(MapBuffer) each(UnmapBuffer) each(MaxNumImageFormats) each(QueryImageFormats)         \
  each(CreateImage) each(DestroyImage) each(PutImage) each(BeginPicture) each(RenderPicture) \
  each(EndPicture) each(QuerySurfaceStatus) each(SyncSurface)
  NULL9_VA_FUNCTIONS(NULL9_VA)
#undef NULL9_VA
  decltype(&vaGetDisplayDRM) GetDisplayDRM;
};

// Nullptr if the library is not there. It stays loaded until the program ends.
const Va* Load() {
  static Va va = {};
  static const bool is_there = [] {
    void* const library = dlopen("libva.so.2", RTLD_NOW | RTLD_LOCAL);
    void* const drm = library ? dlopen("libva-drm.so.2", RTLD_NOW | RTLD_LOCAL) : nullptr;
    if (!drm) return false;
    bool has_all = true;
    const auto find = [&has_all](void* from, const char* name, auto* function) {
      *function = reinterpret_cast<std::remove_pointer_t<decltype(function)>>(dlsym(from, name));
      has_all &= *function != nullptr;
    };
#define NULL9_FIND(name) find(library, "va" #name, &va.name);
    NULL9_VA_FUNCTIONS(NULL9_FIND)
#undef NULL9_FIND
#undef NULL9_VA_FUNCTIONS
    find(drm, "vaGetDisplayDRM", &va.GetDisplayDRM);
    return has_all;
  }();
  return is_there ? &va : nullptr;
}

// It otherwise prints everything to the terminal.
void Ignore(void*, const char*) {}

class Vaapi : public Encoder {
 public:
  Vaapi(const Va& va, const std::string& device, const Wanted& wanted)
      : va_(va), wanted_(wanted) {
    try {
      Open(device);
      Choose();
      MakeSurfaces();
    } catch (...) {
      Close();
      throw;
    }
  }

  ~Vaapi() override { Close(); }

  bool Target(Planes* planes) override {
    if (sent_ - taken_ == kPictures) {
      if (Clock::now() - slots_[taken_ % kPictures].sent > kLongest) {
        throw Failure{ETIMEDOUT, "VA-API"};
      }
      return false;
    }
    Slot& slot = slots_[sent_ % kPictures];
    void* start = nullptr;
    Check(va_.MapBuffer(display_, slot.image.buf, &start), "vaMapBuffer");
    slot.is_mapped = true;
    auto* const bytes = static_cast<uint8_t*>(start);
    *planes = {bytes + slot.image.offsets[0], static_cast<int>(slot.image.pitches[0]),
               bytes + slot.image.offsets[1], static_cast<int>(slot.image.pitches[1])};
    return true;
  }

  void Send(int64_t time_us, bool is_key) override {
    Slot& slot = slots_[sent_ % kPictures];
    slot.is_mapped = false;
    Check(va_.UnmapBuffer(display_, slot.image.buf), "vaUnmapBuffer");
    const auto width = static_cast<unsigned>(wanted_.width);
    const auto height = static_cast<unsigned>(wanted_.height);
    Check(va_.PutImage(display_, slot.picture, slot.image.image_id, 0, 0, width, height, 0, 0,
                       width, height),
          "vaPutImage");
    slot.time_us = time_us;
    slot.sent = Clock::now();
    slot.is_key = is_key || sent_ == 0;
    if (slot.is_key) {
      since_key_ = 0;
      ++keys_;
    }
    Encode(slot);
    ++since_key_;
    ++sent_;
  }

  bool Take(Frame* frame, std::chrono::microseconds patience) override {
    if (sent_ == taken_) return false;
    const Slot& slot = slots_[taken_ % kPictures];
    const auto until = Clock::now() + patience;
    for (;;) {
      VASurfaceStatus status = {};
      Check(va_.QuerySurfaceStatus(display_, slot.picture, &status), "vaQuerySurfaceStatus");
      const auto now = Clock::now();
      if (status == VASurfaceReady || now - slot.sent > kWaitAfter) break;
      if (now >= until) return false;
      std::this_thread::sleep_for(kLookEvery);
    }
    Check(va_.SyncSurface(display_, slot.picture), "vaSyncSurface");
    Read(slot, frame);
    ++taken_;
    return true;
  }

  // It goes along with every picture.
  bool SetBitrate(int kbps) override {
    wanted_.kbps = kbps;
    return true;
  }

  const std::string& name() const override { return name_; }

 private:
  // One picture on its way through the encoder.
  struct Slot {
    VAImage image = {};
    bool is_mapped = false;
    VASurfaceID picture = VA_INVALID_SURFACE;
    VABufferID output = VA_INVALID_ID;
    bool is_key = false;
    int64_t time_us = 0;
    Clock::time_point sent;
  };

  // Owns the buffers that describe one picture.
  class Buffers {
   public:
    explicit Buffers(const Vaapi& ours) : ours_(ours) {}
    ~Buffers() {
      for (int i = 0; i < count_; ++i) ours_.va_.DestroyBuffer(ours_.display_, ids_[i]);
    }
    Buffers(const Buffers&) = delete;
    Buffers& operator=(const Buffers&) = delete;

    void Add(VABufferType type, const void* data, size_t size) {
      VABufferID& id = ids_.at(count_);
      // It only reads the data.
      Check(ours_.va_.CreateBuffer(ours_.display_, ours_.context_, type,
                                   static_cast<unsigned>(size), 1, const_cast<void*>(data), &id),
            "vaCreateBuffer");
      ++count_;
    }

    template <typename Parameter>
    void AddMisc(VAEncMiscParameterType type, const Parameter& parameter) {
      alignas(VAEncMiscParameterBuffer) uint8_t
          bytes[sizeof(VAEncMiscParameterBuffer) + sizeof(Parameter)] = {};
      std::memcpy(bytes, &type, sizeof type);
      std::memcpy(bytes + sizeof(VAEncMiscParameterBuffer), &parameter, sizeof parameter);
      Add(VAEncMiscParameterBufferType, bytes, sizeof bytes);
    }

    void AddHeader(uint32_t type, const Header& header) {
      VAEncPackedHeaderParameterBuffer about = {};
      about.type = type;
      about.bit_length = static_cast<uint32_t>(header.bits);
      about.has_emulation_bytes = 1;
      Add(VAEncPackedHeaderParameterBufferType, &about, sizeof about);
      Add(VAEncPackedHeaderDataBufferType, header.data.data(), header.data.size());
    }

    void Render() {
      Check(ours_.va_.RenderPicture(ours_.display_, ours_.context_, ids_.data(), count_),
            "vaRenderPicture");
    }

   private:
    const Vaapi& ours_;
    std::array<VABufferID, 12> ids_ = {};
    int count_ = 0;
  };

  void Open(const std::string& device) {
    file_ = open(device.c_str(), O_RDWR | O_CLOEXEC);
    if (file_ < 0) throw Failure{errno, "opening the graphics card"};
    display_ = va_.GetDisplayDRM(file_);
    if (!display_) throw Failure{ENODEV, "vaGetDisplayDRM"};
    va_.SetErrorCallback(display_, Ignore, nullptr);
    va_.SetInfoCallback(display_, Ignore, nullptr);
    int major = 0;
    int minor = 0;
    Check(va_.Initialize(display_, &major, &minor), "vaInitialize");
  }

  // Looks for the best encoder that the driver has.
  void Choose() {
    std::vector<VAEntrypoint> found(std::max(1, va_.MaxNumEntrypoints(display_)));
    for (const VAProfile profile :
         {VAProfileH264High, VAProfileH264ConstrainedBaseline}) {
      int count = 0;
      if (va_.QueryConfigEntrypoints(display_, profile, found.data(), &count) !=
          VA_STATUS_SUCCESS) {
        continue;
      }
      const auto end = found.begin() + count;
      // Newer cards of Intel only have the second.
      for (const VAEntrypoint entry : {VAEntrypointEncSlice, VAEntrypointEncSliceLP}) {
        if (std::find(found.begin(), end, entry) != end && Configure(profile, entry)) return;
      }
    }
    throw Failure{ENOTSUP, "no H.264 encoder"};
  }

  bool Configure(VAProfile profile, VAEntrypoint entry) {
    enum { kFormat, kRate, kHeaders, kWidth, kHeight, kCount };
    VAConfigAttrib has[kCount] = {{VAConfigAttribRTFormat, 0},
                                  {VAConfigAttribRateControl, 0},
                                  {VAConfigAttribEncPackedHeaders, 0},
                                  {VAConfigAttribMaxPictureWidth, 0},
                                  {VAConfigAttribMaxPictureHeight, 0}};
    if (va_.GetConfigAttributes(display_, profile, entry, has, kCount) != VA_STATUS_SUCCESS) {
      return false;
    }
    const auto value = [&has](int which) {
      return has[which].value == VA_ATTRIB_NOT_SUPPORTED ? 0 : has[which].value;
    };
    const auto fits = [&value](int which, int length) {
      return !value(which) || static_cast<uint32_t>(length) <= value(which);
    };
    if (!(value(kFormat) & VA_RT_FORMAT_YUV420) || !fits(kWidth, wanted_.width) ||
        !fits(kHeight, wanted_.height)) {
      return false;
    }
    const uint32_t rate = value(kRate) & (VA_RC_CBR | VA_RC_VBR);
    // Without one of these, it can't keep to what the connection can take.
    if (!rate) return false;
    rate_ = rate & VA_RC_CBR ? VA_RC_CBR : VA_RC_VBR;
    // It writes the others by itself.
    headers_ = value(kHeaders) & (VA_ENC_PACKED_HEADER_SEQUENCE | VA_ENC_PACKED_HEADER_SLICE);

    VAConfigAttrib ask[] = {{VAConfigAttribRTFormat, VA_RT_FORMAT_YUV420},
                            {VAConfigAttribRateControl, rate_},
                            {VAConfigAttribEncPackedHeaders, headers_}};
    if (va_.CreateConfig(display_, profile, entry, ask, headers_ ? 3 : 2, &config_) !=
        VA_STATUS_SUCCESS) {
      config_ = VA_INVALID_ID;
      return false;
    }
    is_high_ = profile == VAProfileH264High;
    return true;
  }

  void MakeSurfaces() {
    const auto across = static_cast<unsigned>(wanted_.width + 15) / 16 * 16;
    const auto down = static_cast<unsigned>(wanted_.height + 15) / 16 * 16;
    VASurfaceAttrib nv12 = {};
    nv12.type = VASurfaceAttribPixelFormat;
    nv12.flags = VA_SURFACE_ATTRIB_SETTABLE;
    nv12.value.type = VAGenericValueTypeInteger;
    nv12.value.value.i = VA_FOURCC_NV12;
    // First those for the pictures, and then those that the encoder keeps for itself.
    Check(va_.CreateSurfaces(display_, VA_RT_FORMAT_YUV420, across, down, surfaces_.data(),
                             static_cast<unsigned>(surfaces_.size()), &nv12, 1),
          "vaCreateSurfaces");
    has_surfaces_ = true;
    Check(va_.CreateContext(display_, config_, static_cast<int>(across), static_cast<int>(down),
                            VA_PROGRESSIVE, surfaces_.data(),
                            static_cast<int>(surfaces_.size()), &context_),
          "vaCreateContext");

    std::vector<VAImageFormat> formats(std::max(1, va_.MaxNumImageFormats(display_)));
    int count = 0;
    Check(va_.QueryImageFormats(display_, formats.data(), &count), "vaQueryImageFormats");
    const auto end = formats.begin() + count;
    const auto format = std::find_if(formats.begin(), end, [](const VAImageFormat& one) {
      return one.fourcc == VA_FOURCC_NV12;
    });
    if (format == end) throw Failure{ENOTSUP, "NV12"};
    // As much as the picture itself, which no frame reaches.
    const unsigned most = across * down * 3 / 2 + 4096;
    for (size_t i = 0; i < slots_.size(); ++i) {
      Slot& slot = slots_[i];
      slot.picture = surfaces_[i];
      slot.image.image_id = VA_INVALID_ID;
      Check(va_.CreateImage(display_, &*format, wanted_.width, wanted_.height, &slot.image),
            "vaCreateImage");
      Check(va_.CreateBuffer(display_, context_, VAEncCodedBufferType, most, 1, nullptr,
                             &slot.output),
            "vaCreateBuffer");
    }
  }

  H264Settings Settings() const {
    return {wanted_.width, wanted_.height, wanted_.frame_rate, wanted_.kbps, is_high_};
  }

  void Encode(const Slot& slot) {
    const H264Settings settings = Settings();
    Buffers buffers(*this);
    if (slot.is_key) {
      level_ = LevelOf(settings);
      AddSequence(&buffers);
    }
    AddRate(&buffers);

    VAEncPictureParameterBufferH264 picture = {};
    const VAPictureH264 none = {VA_INVALID_SURFACE, 0, VA_PICTURE_H264_INVALID, 0, 0, {}};
    std::fill(std::begin(picture.ReferenceFrames), std::end(picture.ReferenceFrames), none);
    const VAPictureH264 before = slot.is_key ? none : Reference(1);
    picture.CurrPic = Reference(0);
    picture.CurrPic.flags = 0;
    picture.ReferenceFrames[0] = before;
    picture.coded_buf = slot.output;
    picture.frame_num = static_cast<uint16_t>(FrameNumber(0));
    picture.pic_init_qp = kInitialQp;
    auto& fields = picture.pic_fields.bits;
    fields.idr_pic_flag = slot.is_key;
    fields.reference_pic_flag = 1;
    fields.entropy_coding_mode_flag = is_high_;
    fields.transform_8x8_mode_flag = is_high_;
    fields.deblocking_filter_control_present_flag = 1;
    buffers.Add(VAEncPictureParameterBufferType, &picture, sizeof picture);

    if (slot.is_key && headers_ & VA_ENC_PACKED_HEADER_SEQUENCE) {
      buffers.AddHeader(VAEncPackedHeaderSequence, ParameterSets(settings, level_));
    }
    // Two key frames after each other must differ in this.
    const uint32_t key_id = keys_ % 2;
    if (headers_ & VA_ENC_PACKED_HEADER_SLICE) {
      buffers.AddHeader(VAEncPackedHeaderSlice,
                        SliceHeader(settings, slot.is_key, FrameNumber(0), key_id));
    }
    VAEncSliceParameterBufferH264 slice = {};
    slice.num_macroblocks = static_cast<uint32_t>(Across() * Down());
    slice.macroblock_info = VA_INVALID_ID;
    slice.slice_type = slot.is_key ? 7 : 5;
    slice.idr_pic_id = static_cast<uint16_t>(key_id);
    std::fill(std::begin(slice.RefPicList0), std::end(slice.RefPicList0), none);
    std::fill(std::begin(slice.RefPicList1), std::end(slice.RefPicList1), none);
    slice.RefPicList0[0] = before;
    buffers.Add(VAEncSliceParameterBufferType, &slice, sizeof slice);

    Check(va_.BeginPicture(display_, context_, slot.picture), "vaBeginPicture");
    try {
      buffers.Render();
    } catch (...) {
      va_.EndPicture(display_, context_);
      throw;
    }
    Check(va_.EndPicture(display_, context_), "vaEndPicture");
  }

  void AddSequence(Buffers* buffers) const {
    VAEncSequenceParameterBufferH264 sequence = {};
    sequence.level_idc = static_cast<uint8_t>(level_);
    sequence.intra_period = kFramesInGroup;
    sequence.intra_idr_period = kFramesInGroup;
    sequence.ip_period = 1;
    sequence.bits_per_second = static_cast<uint32_t>(wanted_.kbps) * 1000;
    sequence.max_num_ref_frames = 1;
    sequence.picture_width_in_mbs = static_cast<uint16_t>(Across());
    sequence.picture_height_in_mbs = static_cast<uint16_t>(Down());
    auto& fields = sequence.seq_fields.bits;
    fields.chroma_format_idc = 1;
    fields.frame_mbs_only_flag = 1;
    fields.direct_8x8_inference_flag = 1;
    fields.log2_max_frame_num_minus4 = kLog2MaxFrameNum - 4;
    fields.pic_order_cnt_type = 2;
    const int right = Across() * 16 - wanted_.width;
    const int bottom = Down() * 16 - wanted_.height;
    sequence.frame_cropping_flag = right || bottom;
    sequence.frame_crop_right_offset = static_cast<uint32_t>(right / 2);
    sequence.frame_crop_bottom_offset = static_cast<uint32_t>(bottom / 2);
    sequence.vui_parameters_present_flag = 1;
    auto& about = sequence.vui_fields.bits;
    about.aspect_ratio_info_present_flag = 1;
    about.timing_info_present_flag = 1;
    about.bitstream_restriction_flag = 1;
    about.log2_max_mv_length_horizontal = 15;
    about.log2_max_mv_length_vertical = 15;
    about.motion_vectors_over_pic_boundaries_flag = 1;
    sequence.aspect_ratio_idc = 1;
    sequence.num_units_in_tick = 1;
    sequence.time_scale = static_cast<uint32_t>(wanted_.frame_rate) * 2;
    buffers->Add(VAEncSequenceParameterBufferType, &sequence, sizeof sequence);
  }

  void AddRate(Buffers* buffers) const {
    const uint32_t bits = static_cast<uint32_t>(wanted_.kbps) * 1000;
    VAEncMiscParameterRateControl rate = {};
    rate.bits_per_second = bits;
    rate.target_percentage = rate_ == VA_RC_CBR ? 100 : 90;
    rate.window_size = kBufferMs;
    rate.initial_qp = kInitialQp;
    // Empty bits would only take from others.
    rate.rc_flags.bits.disable_bit_stuffing = 1;
    rate.rc_flags.bits.disable_frame_skip = 1;
    buffers->AddMisc(VAEncMiscParameterTypeRateControl, rate);

    VAEncMiscParameterHRD buffer = {};
    buffer.buffer_size = bits / 1000 * kBufferMs;
    buffer.initial_buffer_fullness = buffer.buffer_size / 4 * 3;
    buffers->AddMisc(VAEncMiscParameterTypeHRD, buffer);

    VAEncMiscParameterFrameRate frames = {};
    frames.framerate = static_cast<uint32_t>(wanted_.frame_rate);
    buffers->AddMisc(VAEncMiscParameterTypeFrameRate, frames);
  }

  void Read(const Slot& slot, Frame* frame) const {
    void* start = nullptr;
    Check(va_.MapBuffer(display_, slot.output, &start), "vaMapBuffer");
    frame->data.clear();
    bool is_whole = true;
    try {
      for (const auto* part = static_cast<const VACodedBufferSegment*>(start); part;
           part = static_cast<const VACodedBufferSegment*>(part->next)) {
        is_whole &= !(part->status & VA_CODED_BUF_STATUS_SLICE_OVERFLOW_MASK);
        const auto* const bytes = static_cast<const uint8_t*>(part->buf);
        frame->data.insert(frame->data.end(), bytes, bytes + part->size);
      }
    } catch (...) {
      va_.UnmapBuffer(display_, slot.output);
      throw;
    }
    Check(va_.UnmapBuffer(display_, slot.output), "vaUnmapBuffer");
    if (!is_whole || frame->data.empty()) throw Failure{EIO, "a frame is not whole"};
    frame->is_key = slot.is_key;
    frame->time_us = slot.time_us;
    frame->took_us =
        std::chrono::duration_cast<std::chrono::microseconds>(Clock::now() - slot.sent).count();
  }

  int Across() const { return (wanted_.width + 15) / 16; }
  int Down() const { return (wanted_.height + 15) / 16; }

  uint32_t FrameNumber(uint64_t ago) const {
    return static_cast<uint32_t>((since_key_ - ago) % (1 << kLog2MaxFrameNum));
  }

  // What the encoder made of the picture that came `ago` pictures before this one.
  VAPictureH264 Reference(uint64_t ago) const {
    VAPictureH264 result = {};
    result.picture_id = surfaces_[kPictures + (sent_ + kReferences - ago) % kReferences];
    result.frame_idx = FrameNumber(ago);
    result.flags = VA_PICTURE_H264_SHORT_TERM_REFERENCE;
    result.TopFieldOrderCnt = result.BottomFieldOrderCnt =
        static_cast<int32_t>((since_key_ - ago) * 2);
    return result;
  }

  void Close() {
    if (display_) {
      for (Slot& slot : slots_) {
        if (slot.is_mapped) va_.UnmapBuffer(display_, slot.image.buf);
        // Until it was made, it is all zeros.
        if (slot.image.num_planes) va_.DestroyImage(display_, slot.image.image_id);
        if (slot.output != VA_INVALID_ID) va_.DestroyBuffer(display_, slot.output);
      }
      if (context_ != VA_INVALID_ID) va_.DestroyContext(display_, context_);
      if (has_surfaces_) {
        va_.DestroySurfaces(display_, surfaces_.data(), static_cast<int>(surfaces_.size()));
      }
      if (config_ != VA_INVALID_ID) va_.DestroyConfig(display_, config_);
      // Also right when it could not be initialized.
      va_.Terminate(display_);
    }
    if (file_ >= 0) close(file_);
  }

  const Va& va_;
  Wanted wanted_;
  const std::string name_ = "VA-API";
  int file_ = -1;
  VADisplay display_ = nullptr;
  VAConfigID config_ = VA_INVALID_ID;
  VAContextID context_ = VA_INVALID_ID;
  uint32_t rate_ = 0;
  uint32_t headers_ = 0;
  bool is_high_ = false;
  int level_ = 0;
  std::array<VASurfaceID, kPictures + kReferences> surfaces_ = {};
  bool has_surfaces_ = false;
  std::array<Slot, kPictures> slots_;
  uint64_t sent_ = 0;
  uint64_t taken_ = 0;
  uint64_t since_key_ = 0;
  uint32_t keys_ = 0;
};

}  // namespace

std::unique_ptr<Encoder> OpenVaapiOn(const std::string& device, const Wanted& wanted,
                                     Failure* failure) {
  *failure = {};
  if (wanted.format != Format::kH264) {
    *failure = {ENOTSUP, NameOf(wanted.format)};
    return nullptr;
  }
  const Va* const va = Load();
  if (!va) {
    *failure = {ENODEV, "libva"};
    return nullptr;
  }
  try {
    return std::make_unique<Vaapi>(*va, device, wanted);
  } catch (const Failure& problem) {
    *failure = problem;
  }
  return nullptr;
}

std::unique_ptr<Encoder> OpenVaapi(const Wanted& wanted, Failure* failure) {
  // The kernel numbers the cards from here.
  constexpr int kFirst = 128;
  constexpr int kMost = 8;
  *failure = {ENODEV, "no graphics card"};
  for (int number = kFirst; number < kFirst + kMost; ++number) {
    const std::string device = "/dev/dri/renderD" + std::to_string(number);
    if (access(device.c_str(), F_OK) != 0) continue;
    if (auto encoder = OpenVaapiOn(device, wanted, failure)) return encoder;
  }
  return nullptr;
}

}  // namespace hw_share
