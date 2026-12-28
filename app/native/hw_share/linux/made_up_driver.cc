// A driver for VA-API without a graphics card, so that vaapi.cc can be tested everywhere. Only
// the test loads it.
//
// It really encodes, in the simplest way that H.264 has: what did not change is skipped, and the
// rest is sent as it is. So a decoder gives exactly the same pictures, if our headers and our
// references are right.
#include <va/va_backend.h>
#include <va/va_enc_h264.h>

#include <cstdint>
#include <cstring>
#include <map>
#include <memory>
#include <vector>

namespace {

// How often a frame is not done yet, so that several are on their way at once.
constexpr int kRetries = 8;

struct Buffer {
  VABufferType type;
  std::vector<uint8_t> data;
  VACodedBufferSegment segment = {};
};

struct Surface {
  int stride;
  int rows;
  std::vector<uint8_t> nv12;
  // How often someone has to ask before it is ready.
  int busy = 0;
};

struct Driver {
  std::map<VAGenericID, std::unique_ptr<Buffer>> buffers;
  std::map<VAGenericID, Surface> surfaces;
  VAGenericID next = 1;
  VASurfaceID target = VA_INVALID_SURFACE;
  std::vector<VABufferID> picture;
  // What the last frame was made into, which the next has to be made from.
  VASurfaceID last = VA_INVALID_SURFACE;
  uint16_t last_number = 0;
  // The number of the last key frame, if nothing came after it.
  int last_key = -1;
  // What each frame is made from that nobody has waited for yet, by its picture. A real card
  // may still be reading it.
  std::map<VASurfaceID, VASurfaceID> in_use;
};

Driver& Of(VADriverContextP context) { return *static_cast<Driver*>(context->pDriverData); }

// Goes on after the bits of the slice header.
class Writer {
 public:
  Writer(std::vector<uint8_t> header, size_t bits) : bytes_(std::move(header)) {
    free_ = static_cast<int>(bytes_.size() * 8 - bits);
    if (free_) {
      last_ = bytes_.back();
      bytes_.pop_back();
    }
    for (const uint8_t byte : bytes_) zeros_ = byte ? 0 : zeros_ + 1;
  }

  void Bit(bool bit) {
    if (!free_) {
      free_ = 8;
      last_ = 0;
    }
    --free_;
    last_ = static_cast<uint8_t>(last_ | bit << free_);
    if (!free_) Put(last_);
  }

  void Number(uint32_t value) {
    int length = 0;
    while ((value + 1) >> (length + 1)) ++length;
    for (int i = 0; i < length; ++i) Bit(false);
    for (int i = length; i >= 0; --i) Bit((value + 1) >> i & 1);
  }

  void Align() {
    while (free_) Bit(false);
  }

  void Put(uint8_t byte) {
    if (zeros_ >= 2 && byte <= 3) {
      bytes_.push_back(3);
      zeros_ = 0;
    }
    bytes_.push_back(byte);
    zeros_ = byte ? 0 : zeros_ + 1;
  }

  std::vector<uint8_t> Finish() {
    Bit(true);
    Align();
    return std::move(bytes_);
  }

 private:
  std::vector<uint8_t> bytes_;
  uint8_t last_ = 0;
  int free_ = 0;
  int zeros_ = 0;
};

bool IsSame(const Surface& a, const Surface& b, int x, int y) {
  const auto row = [](const Surface& of, int line, int from) {
    return &of.nv12[static_cast<size_t>(line) * of.stride + from];
  };
  for (int i = 0; i < 16; ++i) {
    if (std::memcmp(row(a, y * 16 + i, x * 16), row(b, y * 16 + i, x * 16), 16) != 0) return false;
  }
  for (int i = 0; i < 8; ++i) {
    const int line = a.rows + y * 8 + i;
    if (std::memcmp(row(a, line, x * 16), row(b, line, x * 16), 16) != 0) return false;
  }
  return true;
}

void PutBlock(const Surface& from, int x, int y, Writer* to) {
  to->Align();
  for (int i = 0; i < 16; ++i) {
    for (int j = 0; j < 16; ++j) {
      to->Put(from.nv12[static_cast<size_t>(y * 16 + i) * from.stride + x * 16 + j]);
    }
  }
  for (int color = 0; color < 2; ++color) {
    for (int i = 0; i < 8; ++i) {
      for (int j = 0; j < 8; ++j) {
        const size_t line = static_cast<size_t>(from.rows + y * 8 + i) * from.stride;
        to->Put(from.nv12[line + x * 16 + j * 2 + color]);
      }
    }
  }
}

VAStatus Encode(Driver* driver) {
  const VAEncPictureParameterBufferH264* picture = nullptr;
  const VAEncSliceParameterBufferH264* slice = nullptr;
  const VAEncSequenceParameterBufferH264* sequence = nullptr;
  const VAEncPackedHeaderParameterBuffer* about = nullptr;
  bool has_rate = false;
  std::vector<uint8_t> stream;
  std::vector<uint8_t> header;
  size_t bits = 0;
  for (const VABufferID id : driver->picture) {
    const auto found = driver->buffers.find(id);
    if (found == driver->buffers.end()) return VA_STATUS_ERROR_INVALID_BUFFER;
    const Buffer& buffer = *found->second;
    const void* const data = buffer.data.data();
    switch (buffer.type) {
      case VAEncPictureParameterBufferType:
        picture = static_cast<const VAEncPictureParameterBufferH264*>(data);
        break;
      case VAEncSliceParameterBufferType:
        slice = static_cast<const VAEncSliceParameterBufferH264*>(data);
        break;
      case VAEncSequenceParameterBufferType:
        sequence = static_cast<const VAEncSequenceParameterBufferH264*>(data);
        break;
      case VAEncPackedHeaderParameterBufferType:
        about = static_cast<const VAEncPackedHeaderParameterBuffer*>(data);
        break;
      case VAEncMiscParameterBufferType: {
        const auto* const misc = static_cast<const VAEncMiscParameterBuffer*>(data);
        if (misc->type != VAEncMiscParameterTypeRateControl) break;
        VAEncMiscParameterRateControl rate;
        std::memcpy(&rate, misc->data, sizeof rate);
        has_rate = rate.bits_per_second > 0;
        break;
      }
      case VAEncPackedHeaderDataBufferType:
        if (!about || (about->bit_length + 7) / 8 != buffer.data.size()) {
          return VA_STATUS_ERROR_INVALID_PARAMETER;
        }
        if (about->type == VAEncPackedHeaderSequence) {
          stream = buffer.data;
        } else {
          header = buffer.data;
          bits = about->bit_length;
        }
        about = nullptr;
        break;
      default:
        return VA_STATUS_ERROR_UNSUPPORTED_BUFFERTYPE;
    }
  }
  if (!picture || !slice || !has_rate || header.empty()) return VA_STATUS_ERROR_INVALID_PARAMETER;
  const bool is_key = picture->pic_fields.bits.idr_pic_flag;
  if (is_key != (sequence != nullptr) || is_key == stream.empty()) {
    return VA_STATUS_ERROR_INVALID_PARAMETER;
  }
  const VASurfaceID before = slice->RefPicList0[0].picture_id;
  const VASurfaceID made = picture->CurrPic.picture_id;
  if (!is_key && (before != driver->last || before == made ||
                  before != picture->ReferenceFrames[0].picture_id)) {
    return VA_STATUS_ERROR_INVALID_SURFACE;
  }
  for (const auto& [target, from] : driver->in_use) {
    if (target == driver->target || from == made) return VA_STATUS_ERROR_SURFACE_BUSY;
  }
  if (picture->frame_num != (is_key ? 0 : (driver->last_number + 1) % 256) ||
      (is_key && slice->idr_pic_id == driver->last_key)) {
    return VA_STATUS_ERROR_INVALID_PARAMETER;
  }
  driver->last_number = picture->frame_num;
  driver->last_key = is_key ? slice->idr_pic_id : -1;
  driver->in_use[driver->target] = before;

  Surface& input = driver->surfaces.at(driver->target);
  Writer writer(std::move(header), bits);
  uint32_t skipped = 0;
  for (uint32_t at = 0; at < slice->num_macroblocks; ++at) {
    const int x = static_cast<int>(at) % (input.stride / 16);
    const int y = static_cast<int>(at) / (input.stride / 16);
    if (!is_key) {
      if (IsSame(input, driver->surfaces.at(before), x, y)) {
        ++skipped;
        continue;
      }
      writer.Number(skipped);
      skipped = 0;
    }
    // I_PCM, which in a P slice comes after its own five kinds.
    writer.Number(is_key ? 25 : 30);
    PutBlock(input, x, y, &writer);
  }
  if (skipped) writer.Number(skipped);
  const std::vector<uint8_t> coded = writer.Finish();
  stream.insert(stream.end(), coded.begin(), coded.end());

  driver->surfaces.at(made).nv12 = input.nv12;
  driver->last = made;
  input.busy = kRetries;
  driver->buffers.at(picture->coded_buf)->data = std::move(stream);
  return VA_STATUS_SUCCESS;
}

VAStatus Entrypoints(VADriverContextP, VAProfile profile, VAEntrypoint* list, int* count) {
  if (profile != VAProfileH264ConstrainedBaseline) return VA_STATUS_ERROR_UNSUPPORTED_PROFILE;
  list[0] = VAEntrypointEncSlice;
  *count = 1;
  return VA_STATUS_SUCCESS;
}

VAStatus Attributes(VADriverContextP, VAProfile, VAEntrypoint, VAConfigAttrib* list, int count) {
  for (int i = 0; i < count; ++i) {
    switch (list[i].type) {
      case VAConfigAttribRTFormat: list[i].value = VA_RT_FORMAT_YUV420; break;
      case VAConfigAttribRateControl: list[i].value = VA_RC_CQP | VA_RC_CBR; break;
      case VAConfigAttribEncPackedHeaders:
        list[i].value = VA_ENC_PACKED_HEADER_SEQUENCE | VA_ENC_PACKED_HEADER_SLICE;
        break;
      case VAConfigAttribMaxPictureWidth:
      case VAConfigAttribMaxPictureHeight: list[i].value = 4096; break;
      default: list[i].value = VA_ATTRIB_NOT_SUPPORTED;
    }
  }
  return VA_STATUS_SUCCESS;
}

VAStatus CreateSurfaces(VADriverContextP context, unsigned, unsigned width, unsigned height,
                        VASurfaceID* ids, unsigned count, VASurfaceAttrib*, unsigned) {
  for (unsigned i = 0; i < count; ++i) {
    ids[i] = Of(context).next++;
    Of(context).surfaces[ids[i]] = {static_cast<int>(width), static_cast<int>(height),
                                    std::vector<uint8_t>(width * height * 3 / 2)};
  }
  return VA_STATUS_SUCCESS;
}

VAStatus CreateBuffer(VADriverContextP context, VAContextID, VABufferType type, unsigned size,
                      unsigned count, void* data, VABufferID* id) {
  auto buffer = std::make_unique<Buffer>();
  buffer->type = type;
  buffer->data.resize(static_cast<size_t>(size) * count);
  if (data) std::memcpy(buffer->data.data(), data, buffer->data.size());
  *id = Of(context).next++;
  Of(context).buffers[*id] = std::move(buffer);
  return VA_STATUS_SUCCESS;
}

VAStatus MapBuffer(VADriverContextP context, VABufferID id, void** data) {
  Buffer& buffer = *Of(context).buffers.at(id);
  *data = buffer.data.data();
  if (buffer.type == VAEncCodedBufferType) {
    // In two parts, as a driver may do it.
    static VACodedBufferSegment rest;
    const auto size = static_cast<uint32_t>(buffer.data.size());
    buffer.segment = {};
    buffer.segment.size = size / 3;
    buffer.segment.buf = buffer.data.data();
    buffer.segment.next = &rest;
    rest = {};
    rest.size = size - size / 3;
    rest.buf = buffer.data.data() + size / 3;
    *data = &buffer.segment;
  }
  return VA_STATUS_SUCCESS;
}

VAStatus CreateImage(VADriverContextP context, VAImageFormat* format, int width, int height,
                     VAImage* image) {
  *image = {};
  image->image_id = Of(context).next++;
  image->format = *format;
  image->width = static_cast<uint16_t>(width);
  image->height = static_cast<uint16_t>(height);
  // Not just the width, so that mixing them up shows.
  const unsigned stride = static_cast<unsigned>(width + 255) / 256 * 256;
  image->num_planes = 2;
  image->pitches[0] = image->pitches[1] = stride;
  image->offsets[1] = stride * static_cast<unsigned>(height);
  image->data_size = stride * static_cast<unsigned>(height) * 3 / 2;
  // The next number, which PutImage relies on.
  return CreateBuffer(context, 0, VAImageBufferType, image->data_size, 1, nullptr, &image->buf);
}

VAStatus PutImage(VADriverContextP context, VASurfaceID to, VAImageID image, int, int,
                  unsigned width, unsigned height, int, int, unsigned, unsigned) {
  Surface& surface = Of(context).surfaces.at(to);
  const Buffer& from = *Of(context).buffers.at(image + 1);
  const size_t stride = (width + 255) / 256 * 256;
  const auto copy = [&](size_t from_line, size_t to_line) {
    std::memcpy(&surface.nv12[to_line * static_cast<size_t>(surface.stride)],
                &from.data[from_line * stride], width);
  };
  for (size_t y = 0; y < height; ++y) copy(y, y);
  for (size_t y = 0; y < height / 2; ++y) copy(height + y, static_cast<size_t>(surface.rows) + y);
  return VA_STATUS_SUCCESS;
}

VAStatus ImageFormats(VADriverContextP, VAImageFormat* list, int* count) {
  list[0] = {};
  list[0].fourcc = VA_FOURCC_YV12;
  list[1] = {};
  list[1].fourcc = VA_FOURCC_NV12;
  list[1].byte_order = VA_LSB_FIRST;
  list[1].bits_per_pixel = 12;
  *count = 2;
  return VA_STATUS_SUCCESS;
}

VAStatus Status(VADriverContextP context, VASurfaceID id, VASurfaceStatus* status) {
  int& busy = Of(context).surfaces.at(id).busy;
  *status = busy ? VASurfaceRendering : VASurfaceReady;
  if (busy) --busy;
  return VA_STATUS_SUCCESS;
}

VAStatus Destroy(VADriverContextP context) {
  // Whatever is left was forgotten.
  const bool is_clean = Of(context).buffers.empty() && Of(context).surfaces.empty();
  delete &Of(context);
  return is_clean ? VA_STATUS_SUCCESS : VA_STATUS_ERROR_OPERATION_FAILED;
}

template <typename... Arguments>
VAStatus Refuse(VADriverContextP, Arguments...) {
  return VA_STATUS_ERROR_UNIMPLEMENTED;
}

}  // namespace

// libva 2 looks for this name in every driver.
extern "C" __attribute__((visibility("default"))) VAStatus __vaDriverInit_1_0(
    VADriverContextP context) {
  context->pDriverData = new Driver;
  context->version_major = 1;
  context->version_minor = 0;
  context->max_profiles = context->max_entrypoints = context->max_attributes = 1;
  context->max_image_formats = 2;
  context->max_subpic_formats = context->max_display_attributes = 1;
  context->str_vendor = "Null9's made-up driver";
  VADriverVTable& to = *context->vtable;
  to.vaTerminate = Destroy;
  to.vaQueryConfigProfiles = [](VADriverContextP, VAProfile* list, int* count) {
    list[0] = VAProfileH264ConstrainedBaseline;
    *count = 1;
    return VA_STATUS_SUCCESS;
  };
  to.vaQueryConfigEntrypoints = Entrypoints;
  to.vaGetConfigAttributes = Attributes;
  to.vaCreateConfig = [](VADriverContextP, VAProfile, VAEntrypoint, VAConfigAttrib*, int,
                         VAConfigID* id) {
    *id = 1;
    return VA_STATUS_SUCCESS;
  };
  to.vaDestroyConfig = [](VADriverContextP, VAConfigID) { return VA_STATUS_SUCCESS; };
  to.vaQueryConfigAttributes = Refuse;
  to.vaCreateSurfaces = Refuse;
  to.vaCreateSurfaces2 = CreateSurfaces;
  to.vaDestroySurfaces = [](VADriverContextP context, VASurfaceID* ids, int count) {
    for (int i = 0; i < count; ++i) Of(context).surfaces.erase(ids[i]);
    return VA_STATUS_SUCCESS;
  };
  to.vaCreateContext = [](VADriverContextP, VAConfigID, int, int, int, VASurfaceID*, int,
                          VAContextID* id) {
    *id = 1;
    return VA_STATUS_SUCCESS;
  };
  to.vaDestroyContext = [](VADriverContextP, VAContextID) { return VA_STATUS_SUCCESS; };
  to.vaCreateBuffer = CreateBuffer;
  to.vaBufferSetNumElements = Refuse;
  to.vaMapBuffer = MapBuffer;
  to.vaUnmapBuffer = [](VADriverContextP, VABufferID) { return VA_STATUS_SUCCESS; };
  to.vaDestroyBuffer = [](VADriverContextP context, VABufferID id) {
    return Of(context).buffers.erase(id) ? VA_STATUS_SUCCESS : VA_STATUS_ERROR_INVALID_BUFFER;
  };
  to.vaBeginPicture = [](VADriverContextP context, VAContextID, VASurfaceID target) {
    Of(context).target = target;
    Of(context).picture.clear();
    return VA_STATUS_SUCCESS;
  };
  to.vaRenderPicture = [](VADriverContextP context, VAContextID, VABufferID* ids, int count) {
    auto& all = Of(context).picture;
    all.insert(all.end(), ids, ids + count);
    return VA_STATUS_SUCCESS;
  };
  to.vaEndPicture = [](VADriverContextP context, VAContextID) { return Encode(&Of(context)); };
  to.vaSyncSurface = [](VADriverContextP context, VASurfaceID id) {
    Of(context).in_use.erase(id);
    return VA_STATUS_SUCCESS;
  };
  to.vaQuerySurfaceStatus = Status;
  to.vaPutSurface = Refuse;
  to.vaQueryImageFormats = ImageFormats;
  to.vaCreateImage = CreateImage;
  to.vaDeriveImage = Refuse;
  to.vaDestroyImage = [](VADriverContextP context, VAImageID id) {
    Of(context).buffers.erase(id + 1);
    return VA_STATUS_SUCCESS;
  };
  to.vaSetImagePalette = Refuse;
  to.vaGetImage = Refuse;
  to.vaPutImage = PutImage;
  to.vaQuerySubpictureFormats = Refuse;
  to.vaCreateSubpicture = Refuse;
  to.vaDestroySubpicture = Refuse;
  to.vaSetSubpictureImage = Refuse;
  to.vaSetSubpictureChromakey = Refuse;
  to.vaSetSubpictureGlobalAlpha = Refuse;
  to.vaAssociateSubpicture = Refuse;
  to.vaDeassociateSubpicture = Refuse;
  to.vaQueryDisplayAttributes = Refuse;
  to.vaGetDisplayAttributes = Refuse;
  to.vaSetDisplayAttributes = Refuse;
  return VA_STATUS_SUCCESS;
}
