#include "h265_decoder.h"

#include <windows.h>

#include <d3d11_4.h>
#include <dxva.h>
#include <wrl/client.h>

#include <algorithm>
#include <cstring>
#include <iterator>
#include <optional>
#include <vector>

#include "failure.h"
#include "on_card.h"

namespace hw_watch::h265 {

namespace {

using Microsoft::WRL::ComPtr;

const GUID& kProfile = D3D11_DECODER_PROFILE_HEVC_VLD_MAIN;
// Drivers want the size of the pictures' memory, and of what they read, in steps of this.
constexpr UINT kStep = 128;
constexpr uint8_t kNoPicture = 0xff;

constexpr UINT RoundUp(UINT value) { return (value + kStep - 1) / kStep * kStep; }

// The values of a frame in the form that every driver takes: Microsoft's "DirectX Video
// Acceleration Specification for High Efficiency Video Coding".
DXVA_PicParams_HEVC Describe(const SafeFrame& frame, uint8_t place,
                             const std::vector<uint8_t>& places, UINT number) {
  const Sequence& sequence = frame.sequence;
  const Picture& picture = frame.picture;
  const auto to_byte = [](uint32_t value) { return static_cast<UCHAR>(value); };
  const auto with_sign = [](int32_t value) { return static_cast<CHAR>(value); };
  DXVA_PicParams_HEVC all = {};
  all.PicWidthInMinCbsY = static_cast<USHORT>(sequence.width >> sequence.smallest_block);
  all.PicHeightInMinCbsY = static_cast<USHORT>(sequence.height >> sequence.smallest_block);
  all.chroma_format_idc = 1;
  all.log2_max_pic_order_cnt_lsb_minus4 = static_cast<USHORT>(sequence.order_bits - 4);
  all.CurrPic.bPicEntry = place;
  all.sps_max_dec_pic_buffering_minus1 = to_byte(sequence.pictures - 1);
  all.log2_min_luma_coding_block_size_minus3 = to_byte(sequence.smallest_block - 3);
  all.log2_diff_max_min_luma_coding_block_size =
      to_byte(sequence.largest_block - sequence.smallest_block);
  all.log2_min_transform_block_size_minus2 = to_byte(sequence.smallest_transform - 2);
  all.log2_diff_max_min_transform_block_size =
      to_byte(sequence.largest_transform - sequence.smallest_transform);
  all.max_transform_hierarchy_depth_inter = to_byte(sequence.depth_predicted);
  all.max_transform_hierarchy_depth_intra = to_byte(sequence.depth_intra);
  all.num_short_term_ref_pic_sets =
      static_cast<UCHAR>(sequence.known_references.size());
  all.num_ref_idx_l0_default_active_minus1 = to_byte(picture.references[0] - 1);
  all.num_ref_idx_l1_default_active_minus1 = to_byte(picture.references[1] - 1);
  all.init_qp_minus26 = with_sign(picture.start_quality);
  all.wNumBitsForShortTermRPSInSlice = static_cast<USHORT>(frame.reference_bits);

  all.amp_enabled_flag = sequence.has_uneven_parts;
  all.sample_adaptive_offset_enabled_flag = sequence.has_sample_offsets;
  all.sps_temporal_mvp_enabled_flag = sequence.has_earlier_motion;
  all.strong_intra_smoothing_enabled_flag = sequence.has_strong_smoothing;
  all.dependent_slice_segments_enabled_flag = picture.may_join_slices;
  all.sign_data_hiding_enabled_flag = picture.hides_signs;
  all.cabac_init_present_flag = picture.has_start_choice;

  all.constrained_intra_pred_flag = picture.is_intra_apart;
  all.transform_skip_enabled_flag = picture.skips_transforms;
  all.cu_qp_delta_enabled_flag = picture.changes_quality;
  all.pps_slice_chroma_qp_offsets_present_flag = picture.has_color_offsets_in_slices;
  all.pps_loop_filter_across_slices_enabled_flag = picture.filters_across_slices;
  all.deblocking_filter_override_enabled_flag = picture.can_change_deblocking;
  all.pps_deblocking_filter_disabled_flag = picture.is_deblocking_off;
  all.IrapPicFlag = frame.is_key;
  all.IdrPicFlag = frame.is_key;
  all.IntraPicFlag = frame.is_key;

  all.pps_cb_qp_offset = with_sign(picture.color_offset[0]);
  all.pps_cr_qp_offset = with_sign(picture.color_offset[1]);
  all.diff_cu_qp_delta_depth = to_byte(picture.quality_depth);
  all.pps_beta_offset_div2 = with_sign(picture.deblocking[0]);
  all.pps_tc_offset_div2 = with_sign(picture.deblocking[1]);
  all.log2_parallel_merge_level_minus2 = to_byte(picture.merge_level - 2);
  all.CurrPicOrderCntVal = frame.order;

  for (auto& entry : all.RefPicList) entry.bPicEntry = kNoPicture;
  std::fill(std::begin(all.RefPicSetStCurrBefore), std::end(all.RefPicSetStCurrBefore), kNoPicture);
  std::fill(std::begin(all.RefPicSetStCurrAfter), std::end(all.RefPicSetStCurrAfter), kNoPicture);
  std::fill(std::begin(all.RefPicSetLtCurr), std::end(all.RefPicSetLtCurr), kNoPicture);
  size_t used = 0;
  for (size_t i = 0; i < frame.references.size(); ++i) {
    // The filter holds to both limits.
    if (i >= std::size(all.RefPicList)) throw Failure{E_UNEXPECTED, "too many references"};
    all.RefPicList[i].bPicEntry = places[i];
    all.PicOrderCntValList[i] = frame.order - static_cast<INT>(frame.references[i].back);
    if (!frame.references[i].is_used) continue;
    if (used >= std::size(all.RefPicSetStCurrBefore)) {
      throw Failure{E_UNEXPECTED, "too many references"};
    }
    all.RefPicSetStCurrBefore[used++] = static_cast<UCHAR>(i);
  }
  all.StatusReportFeedbackNumber = number;
  return all;
}

class DecoderImpl : public Decoder {
 public:
  DecoderImpl() : device_(FindCard(kProfile)) {
    device_->GetImmediateContext(&context_);
    Check(device_.As(&video_), "ID3D11VideoDevice");
    Check(context_.As(&video_context_), "ID3D11VideoContext");
  }

  void Decode(const SafeFrame& frame, const TakePlanes& take) override {
    if (!decoder_ || frame.shape != shape_ || frame.sequence.pictures != pictures_) {
      if (!frame.is_key) throw Failure{E_UNEXPECTED, "a change without a key frame"};
      Begin(frame);
    }

    // Where the earlier pictures are. All others have no use any more.
    std::vector<uint8_t> places;
    std::vector<std::optional<int32_t>> kept(orders_.size());
    for (const auto& reference : frame.references) {
      const int32_t order = frame.order - static_cast<int32_t>(reference.back);
      const auto found = std::find(orders_.begin(), orders_.end(), order);
      if (found == orders_.end()) throw Failure{E_UNEXPECTED, "a missing reference"};
      const auto place = static_cast<size_t>(found - orders_.begin());
      places.push_back(static_cast<uint8_t>(place));
      kept[place] = order;
    }
    const auto free = std::find(kept.begin(), kept.end(), std::nullopt);
    if (free == kept.end()) throw Failure{E_UNEXPECTED, "no place for the picture"};
    const auto place = static_cast<size_t>(free - kept.begin());

    // The card may still be busy with the picture before this one.
    HRESULT begun = E_PENDING;
    for (int attempt = 0; attempt < 200 && begun == E_PENDING; ++attempt) {
      if (attempt > 0) Sleep(1);
      begun = video_context_->DecoderBeginFrame(decoder_.Get(), views_[place].Get(), 0, nullptr);
    }
    Check(begun, "DecoderBeginFrame");
    const DXVA_PicParams_HEVC about =
        Describe(frame, static_cast<uint8_t>(place), places, ++number_);
    std::memcpy(Open(D3D11_VIDEO_DECODER_BUFFER_PICTURE_PARAMETERS, sizeof(about)), &about,
                sizeof(about));
    Close(D3D11_VIDEO_DECODER_BUFFER_PICTURE_PARAMETERS);
    const UINT size = PutSlices(frame);

    D3D11_VIDEO_DECODER_BUFFER_DESC buffers[3] = {};
    buffers[0].BufferType = D3D11_VIDEO_DECODER_BUFFER_PICTURE_PARAMETERS;
    buffers[0].DataSize = sizeof(about);
    buffers[1].BufferType = D3D11_VIDEO_DECODER_BUFFER_BITSTREAM;
    buffers[1].DataSize = size;
    buffers[2].BufferType = D3D11_VIDEO_DECODER_BUFFER_SLICE_CONTROL;
    buffers[2].DataSize = static_cast<UINT>(frame.slices.size() * sizeof(DXVA_Slice_HEVC_Short));
    Check(video_context_->SubmitDecoderBuffers(decoder_.Get(), 3, buffers),
          "SubmitDecoderBuffers");
    Check(video_context_->DecoderEndFrame(decoder_.Get()), "DecoderEndFrame");

    kept[place] = frame.order;
    orders_ = std::move(kept);
    read_back_.Read(device_.Get(), texture_.Get(), static_cast<UINT>(place), shape_, take);
  }

 private:
  void Begin(const SafeFrame& frame) {
    if (!CanDecode(device_.Get(), kProfile, frame.shape.coded_width, frame.shape.coded_height)) {
      throw Failure{E_NOTIMPL, "a picture of this size"};
    }
    views_.clear();
    decoder_.Reset();
    shape_ = frame.shape;
    pictures_ = frame.sequence.pictures;
    orders_.assign(pictures_, std::nullopt);

    D3D11_VIDEO_DECODER_DESC about = {};
    about.Guid = kProfile;
    about.SampleWidth = static_cast<UINT>(shape_.coded_width);
    about.SampleHeight = static_cast<UINT>(shape_.coded_height);
    about.OutputFormat = DXGI_FORMAT_NV12;
    UINT ways = 0;
    Check(video_->GetVideoDecoderConfigCount(&about, &ways), "GetVideoDecoderConfigCount");
    std::optional<D3D11_VIDEO_DECODER_CONFIG> chosen;
    for (UINT i = 0; i < ways && !chosen; ++i) {
      D3D11_VIDEO_DECODER_CONFIG way = {};
      Check(video_->GetVideoDecoderConfig(&about, i, &way), "GetVideoDecoderConfig");
      // The card reads the slices itself. There is no other way for H.265.
      if (way.ConfigBitstreamRaw == 1) chosen = way;
    }
    if (!chosen) throw Failure{E_NOTIMPL, "a way to decode"};
    Check(video_->CreateVideoDecoder(&about, &*chosen, &decoder_), "CreateVideoDecoder");

    D3D11_TEXTURE2D_DESC picture = {};
    picture.Width = RoundUp(about.SampleWidth);
    picture.Height = RoundUp(about.SampleHeight);
    picture.MipLevels = 1;
    picture.ArraySize = pictures_;
    picture.Format = DXGI_FORMAT_NV12;
    picture.SampleDesc.Count = 1;
    picture.Usage = D3D11_USAGE_DEFAULT;
    picture.BindFlags = D3D11_BIND_DECODER;
    Check(device_->CreateTexture2D(&picture, nullptr, texture_.ReleaseAndGetAddressOf()),
          "memory for the pictures");
    for (UINT i = 0; i < pictures_; ++i) {
      D3D11_VIDEO_DECODER_OUTPUT_VIEW_DESC where = {};
      where.DecodeProfile = kProfile;
      where.ViewDimension = D3D11_VDOV_DIMENSION_TEXTURE2D;
      where.Texture2D.ArraySlice = i;
      ComPtr<ID3D11VideoDecoderOutputView> view;
      Check(video_->CreateVideoDecoderOutputView(texture_.Get(), &where, &view),
            "CreateVideoDecoderOutputView");
      views_.push_back(std::move(view));
    }
  }

  // A buffer of the driver with room for this many bytes.
  uint8_t* Open(D3D11_VIDEO_DECODER_BUFFER_TYPE type, size_t size) {
    void* data = nullptr;
    UINT room = 0;
    Check(video_context_->GetDecoderBuffer(decoder_.Get(), type, &room, &data),
          "GetDecoderBuffer");
    if (!data || room < size) throw Failure{E_OUTOFMEMORY, "room in the driver's buffer"};
    room_ = room;
    return static_cast<uint8_t*>(data);
  }

  void Close(D3D11_VIDEO_DECODER_BUFFER_TYPE type) {
    Check(video_context_->ReleaseDecoderBuffer(decoder_.Get(), type), "ReleaseDecoderBuffer");
  }

  // Each slice after the bytes 0, 0, 1. Gives the size of all of them.
  UINT PutSlices(const SafeFrame& frame) {
    constexpr uint8_t kStart[] = {0, 0, 1};
    size_t size = 0;
    for (const auto& slice : frame.slices) size += sizeof(kStart) + slice.size;
    uint8_t* const data = Open(D3D11_VIDEO_DECODER_BUFFER_BITSTREAM, size);
    const size_t whole = std::min<size_t>(RoundUp(static_cast<UINT>(size)), room_);
    std::vector<DXVA_Slice_HEVC_Short> list;
    size_t at = 0;
    for (const auto& slice : frame.slices) {
      DXVA_Slice_HEVC_Short about = {};
      about.BSNALunitDataLocation = static_cast<UINT>(at);
      about.SliceBytesInBuffer = static_cast<UINT>(sizeof(kStart) + slice.size);
      std::memcpy(data + at, kStart, sizeof(kStart));
      std::memcpy(data + at + sizeof(kStart), frame.data.data() + slice.begin, slice.size);
      at += about.SliceBytesInBuffer;
      list.push_back(about);
    }
    std::memset(data + at, 0, whole - at);
    list.back().SliceBytesInBuffer += static_cast<UINT>(whole - at);
    Close(D3D11_VIDEO_DECODER_BUFFER_BITSTREAM);

    const size_t length = list.size() * sizeof(list[0]);
    std::memcpy(Open(D3D11_VIDEO_DECODER_BUFFER_SLICE_CONTROL, length), list.data(), length);
    Close(D3D11_VIDEO_DECODER_BUFFER_SLICE_CONTROL);
    return static_cast<UINT>(whole);
  }

  ComPtr<ID3D11Device> device_;
  ComPtr<ID3D11DeviceContext> context_;
  ComPtr<ID3D11VideoDevice> video_;
  ComPtr<ID3D11VideoContext> video_context_;
  ComPtr<ID3D11VideoDecoder> decoder_;
  // As many pictures as the stream asks for, and which of them hold one that is still needed.
  ComPtr<ID3D11Texture2D> texture_;
  std::vector<ComPtr<ID3D11VideoDecoderOutputView>> views_;
  std::vector<std::optional<int32_t>> orders_;
  ReadBack read_back_;
  Shape shape_;
  uint32_t pictures_ = 0;
  UINT room_ = 0;
  UINT number_ = 0;
};

}  // namespace

std::unique_ptr<Decoder> OpenDecoder() { return std::make_unique<DecoderImpl>(); }

}  // namespace hw_watch::h265
