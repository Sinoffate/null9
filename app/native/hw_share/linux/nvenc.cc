// NVIDIA's own encoder. The pictures come from the computer's memory.
#include <dlfcn.h>

#include <array>
#include <cerrno>
#include <condition_variable>
#include <deque>
#include <mutex>
#include <new>
#include <thread>
#include <utility>

#include "../nvenc_settings.h"
#include "encoder.h"

namespace hw_share {

namespace {

using Clock = std::chrono::steady_clock;

// NVIDIA asks for at least four.
constexpr int kPictures = 6;
// How long one picture may take before we give up on the encoder.
constexpr auto kLongest = std::chrono::seconds(2);

void Check(NVENCSTATUS status, const char* where) {
  if (status != NV_ENC_SUCCESS) throw Failure{static_cast<int>(status), where};
}

template <typename Function>
bool Find(void* library, const char* name, Function* function) {
  *function = reinterpret_cast<Function>(dlsym(library, name));
  return *function;
}

// The part of CUDA that NVENC needs: a way to say which card. It is a part of the driver.
struct Cuda {
  int (*init)(unsigned);
  int (*count)(int*);
  int (*device)(int*, int);
  int (*create)(void**, unsigned, int);
  int (*destroy)(void*);
  int (*pop)(void**);
};

struct Driver {
  Cuda cuda;
  NV_ENCODE_API_FUNCTION_LIST nv;
};

// The driver's functions, or nullptr if there is no NVIDIA driver or it is too old. They stay
// loaded until the program ends.
const Driver* Load() {
  static Driver driver = {};
  static const bool is_there = [] {
    void* const cuda = dlopen("libcuda.so.1", RTLD_NOW | RTLD_LOCAL);
    void* const encode = cuda ? dlopen("libnvidia-encode.so.1", RTLD_NOW | RTLD_LOCAL) : nullptr;
    if (!encode) return false;
    Cuda& to = driver.cuda;
    if (!Find(cuda, "cuInit", &to.init) || !Find(cuda, "cuDeviceGetCount", &to.count) ||
        !Find(cuda, "cuDeviceGet", &to.device) || !Find(cuda, "cuCtxCreate_v2", &to.create) ||
        !Find(cuda, "cuCtxDestroy_v2", &to.destroy) ||
        !Find(cuda, "cuCtxPopCurrent_v2", &to.pop) || to.init(0) != 0) {
      return false;
    }
    NVENCSTATUS (*version)(uint32_t*);
    NVENCSTATUS (*create)(NV_ENCODE_API_FUNCTION_LIST*);
    uint32_t newest = 0;
    driver.nv.version = NV_ENCODE_API_FUNCTION_LIST_VER;
    return Find(encode, "NvEncodeAPIGetMaxSupportedVersion", &version) &&
           Find(encode, "NvEncodeAPICreateInstance", &create) &&
           version(&newest) == NV_ENC_SUCCESS &&
           newest >= (NVENCAPI_MAJOR_VERSION << 4 | NVENCAPI_MINOR_VERSION) &&
           create(&driver.nv) == NV_ENC_SUCCESS;
  }();
  return is_there ? &driver : nullptr;
}

class Nvenc : public Encoder {
 public:
  Nvenc(const Driver& driver, int card, const Wanted& wanted, int preset)
      : cuda_(driver.cuda),
        nv_(driver.nv),
        name_("NVIDIA NVENC, preset P" + std::to_string(preset)) {
    int device = 0;
    if (const int code = cuda_.device(&device, card)) throw Failure{code, "cuDeviceGet"};
    if (const int code = cuda_.create(&card_, 0, device)) throw Failure{code, "cuCtxCreate"};
    // It is now set for this thread, but NVENC sets it by itself.
    void* ours = nullptr;
    cuda_.pop(&ours);

    try {
      NV_ENC_OPEN_ENCODE_SESSION_EX_PARAMS session = {};
      session.version = NV_ENC_OPEN_ENCODE_SESSION_EX_PARAMS_VER;
      session.device = card_;
      session.deviceType = NV_ENC_DEVICE_TYPE_CUDA;
      session.apiVersion = NVENCAPI_VERSION;
      Check(nv_.nvEncOpenEncodeSessionEx(&session, &encoder_), "NvEncOpenEncodeSessionEx");
      Check(AskPreset(nv_, encoder_, preset, &config_), "NvEncGetEncodePresetConfigEx");
      Fill(wanted.width, wanted.height, wanted.frame_rate, wanted.kbps, preset, &settings_,
           &config_);
      Check(nv_.nvEncInitializeEncoder(encoder_, &settings_), "NvEncInitializeEncoder");
      MakeSlots();
      waiter_ = std::thread([this] { WaitForFrames(); });
    } catch (...) {
      Close();
      throw;
    }
  }

  ~Nvenc() override { Close(); }

  bool Target(Planes* planes) override {
    {
      const std::lock_guard lock(mutex_);
      ThrowFailure();
      if (busy_ == kPictures) {
        // The next one is then the oldest.
        if (Clock::now() - slots_[next_].sent > kLongest) throw Failure{ETIMEDOUT, "NVENC"};
        return false;
      }
    }
    // It is not busy, so the waiter leaves it alone.
    Slot& slot = slots_[next_];
    NV_ENC_LOCK_INPUT_BUFFER locked = {};
    locked.version = NV_ENC_LOCK_INPUT_BUFFER_VER;
    locked.inputBuffer = slot.input;
    Check(nv_.nvEncLockInputBuffer(encoder_, &locked), "NvEncLockInputBuffer");
    slot.is_locked = true;
    slot.stride = locked.pitch;
    auto* const first = static_cast<uint8_t*>(locked.bufferDataPtr);
    const auto stride = static_cast<int>(locked.pitch);
    *planes = {first, stride, first + static_cast<size_t>(stride) * settings_.encodeHeight,
               stride};
    return true;
  }

  void Send(int64_t time_us, bool is_key) override {
    Slot& slot = slots_[next_];
    slot.is_locked = false;
    Check(nv_.nvEncUnlockInputBuffer(encoder_, slot.input), "NvEncUnlockInputBuffer");
    slot.time_us = time_us;
    slot.sent = Clock::now();

    NV_ENC_PIC_PARAMS picture = {};
    picture.version = NV_ENC_PIC_PARAMS_VER;
    picture.inputWidth = settings_.encodeWidth;
    picture.inputHeight = settings_.encodeHeight;
    picture.inputPitch = slot.stride;
    picture.inputBuffer = slot.input;
    picture.bufferFmt = NV_ENC_BUFFER_FORMAT_NV12;
    picture.pictureStruct = NV_ENC_PIC_STRUCT_FRAME;
    picture.inputTimeStamp = static_cast<uint64_t>(time_us);
    picture.outputBitstream = slot.output;
    if (is_key) picture.encodePicFlags = NV_ENC_PIC_FLAG_FORCEIDR | NV_ENC_PIC_FLAG_OUTPUT_SPSPPS;
    Check(nv_.nvEncEncodePicture(encoder_, &picture), "NvEncEncodePicture");

    const std::lock_guard lock(mutex_);
    next_ = (next_ + 1) % kPictures;
    ++busy_;
    changed_.notify_all();
  }

  bool Take(Frame* frame, std::chrono::microseconds patience) override {
    std::unique_lock lock(mutex_);
    changed_.wait_for(lock, patience, [this] { return !done_.empty() || failure_.where; });
    if (done_.empty()) {
      ThrowFailure();
      return false;
    }
    *frame = std::move(done_.front());
    done_.pop_front();
    return true;
  }

  bool SetBitrate(int kbps) override {
    SetRate(kbps, &settings_, &config_);
    NV_ENC_RECONFIGURE_PARAMS change = {};
    change.version = NV_ENC_RECONFIGURE_PARAMS_VER;
    change.reInitEncodeParams = settings_;
    return nv_.nvEncReconfigureEncoder(encoder_, &change) == NV_ENC_SUCCESS;
  }

  const std::string& name() const override { return name_; }

 private:
  // One picture on its way through the encoder.
  struct Slot {
    NV_ENC_INPUT_PTR input = nullptr;
    NV_ENC_OUTPUT_PTR output = nullptr;
    bool is_locked = false;
    uint32_t stride = 0;
    int64_t time_us = 0;
    Clock::time_point sent;
  };

  void MakeSlots() {
    for (Slot& slot : slots_) {
      NV_ENC_CREATE_INPUT_BUFFER input = {};
      input.version = NV_ENC_CREATE_INPUT_BUFFER_VER;
      input.width = settings_.encodeWidth;
      input.height = settings_.encodeHeight;
      input.bufferFmt = NV_ENC_BUFFER_FORMAT_NV12;
      Check(nv_.nvEncCreateInputBuffer(encoder_, &input), "NvEncCreateInputBuffer");
      slot.input = input.inputBuffer;

      NV_ENC_CREATE_BITSTREAM_BUFFER output = {};
      output.version = NV_ENC_CREATE_BITSTREAM_BUFFER_VER;
      Check(nv_.nvEncCreateBitstreamBuffer(encoder_, &output), "NvEncCreateBitstreamBuffer");
      slot.output = output.bitstreamBuffer;
    }
  }

  // Runs on a thread of its own, because under Linux only a call that waits says when a frame
  // is done.
  void WaitForFrames() {
    try {
      for (int at = 0;; at = (at + 1) % kPictures) {
        {
          std::unique_lock lock(mutex_);
          changed_.wait(lock, [this] { return busy_ > 0 || is_closing_; });
          // What was sent is still finished, because the encoder is using it.
          if (busy_ == 0) return;
        }
        Frame frame = Read(slots_[at]);
        const std::lock_guard lock(mutex_);
        done_.push_back(std::move(frame));
        --busy_;
        changed_.notify_all();
      }
    } catch (const Failure& failure) {
      Fail(failure);
    } catch (const std::bad_alloc&) {
      Fail({ENOMEM, "copying a frame"});
    }
  }

  void Fail(const Failure& failure) {
    const std::lock_guard lock(mutex_);
    failure_ = failure;
    changed_.notify_all();
  }

  Frame Read(const Slot& slot) {
    NV_ENC_LOCK_BITSTREAM locked = {};
    locked.version = NV_ENC_LOCK_BITSTREAM_VER;
    locked.outputBitstream = slot.output;
    Check(nv_.nvEncLockBitstream(encoder_, &locked), "NvEncLockBitstream");
    Frame frame;
    const auto* const bytes = static_cast<const uint8_t*>(locked.bitstreamBufferPtr);
    try {
      frame.data.assign(bytes, bytes + locked.bitstreamSizeInBytes);
    } catch (...) {
      nv_.nvEncUnlockBitstream(encoder_, slot.output);
      throw;
    }
    frame.is_key = locked.pictureType == NV_ENC_PIC_TYPE_IDR;
    Check(nv_.nvEncUnlockBitstream(encoder_, slot.output), "NvEncUnlockBitstream");
    frame.time_us = slot.time_us;
    frame.took_us =
        std::chrono::duration_cast<std::chrono::microseconds>(Clock::now() - slot.sent).count();
    return frame;
  }

  // The caller holds the lock.
  void ThrowFailure() const {
    if (failure_.where) throw failure_;
  }

  void Close() {
    if (waiter_.joinable()) {
      {
        const std::lock_guard lock(mutex_);
        is_closing_ = true;
        changed_.notify_all();
      }
      waiter_.join();
    }
    for (Slot& slot : slots_) {
      if (slot.is_locked) nv_.nvEncUnlockInputBuffer(encoder_, slot.input);
      if (slot.input) nv_.nvEncDestroyInputBuffer(encoder_, slot.input);
      if (slot.output) nv_.nvEncDestroyBitstreamBuffer(encoder_, slot.output);
    }
    // NVIDIA asks for this even when opening it failed.
    if (encoder_) nv_.nvEncDestroyEncoder(encoder_);
    if (card_) cuda_.destroy(card_);
  }

  const Cuda& cuda_;
  const NV_ENCODE_API_FUNCTION_LIST& nv_;
  const std::string name_;
  void* card_ = nullptr;
  void* encoder_ = nullptr;
  NV_ENC_CONFIG config_ = {};
  NV_ENC_INITIALIZE_PARAMS settings_ = {};
  std::array<Slot, kPictures> slots_;
  // Only the thread that sends uses this.
  int next_ = 0;

  std::mutex mutex_;
  std::condition_variable changed_;
  int busy_ = 0;
  bool is_closing_ = false;
  Failure failure_ = {};
  std::deque<Frame> done_;
  std::thread waiter_;
};

}  // namespace

std::unique_ptr<Encoder> OpenNvenc(const Wanted& wanted, int preset, Failure* failure) {
  *failure = {};
  if (preset < kFastestPreset || preset > kBestPreset) {
    *failure = {EINVAL, "preset"};
    return nullptr;
  }
  const Driver* const driver = Load();
  int count = 0;
  if (!driver || driver->cuda.count(&count) != 0) {
    *failure = {ENODEV, "NVIDIA's driver"};
    return nullptr;
  }
  for (int card = 0; card < count; ++card) {
    try {
      return std::make_unique<Nvenc>(*driver, card, wanted, preset);
    } catch (const Failure& problem) {
      *failure = problem;
    }
  }
  return nullptr;
}

}  // namespace hw_share
