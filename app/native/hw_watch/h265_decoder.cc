#include "h265_decoder.h"

#include <windows.h>

#include <d3d11_4.h>
#include <dxva.h>

#include <algorithm>
#include <iterator>
#include <optional>
#include <utility>
#include <vector>

#include "driver.h"
#include "failure.h"

namespace hw_watch::h265 {

namespace {

constexpr uint8_t kNoPicture = 0xff;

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
  void Decode(const SafeFrame& frame, const TakePlanes& take) override {
    if (!driver_.IsFor(frame.shape, frame.sequence.pictures)) {
      if (!frame.is_key) throw Failure{E_UNEXPECTED, "a change without a key frame"};
      driver_.Prepare(frame.shape, frame.sequence.pictures);
      orders_.assign(frame.sequence.pictures, std::nullopt);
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

    driver_.Begin(place);
    const DXVA_PicParams_HEVC about =
        Describe(frame, static_cast<uint8_t>(place), places, ++number_);
    driver_.Put(D3D11_VIDEO_DECODER_BUFFER_PICTURE_PARAMETERS, &about, sizeof(about));
    PutSlices(frame);
    driver_.Finish(take);
    kept[place] = frame.order;
    orders_ = std::move(kept);
  }

 private:
  // Each slice after the bytes 0, 0, 1.
  void PutSlices(const SafeFrame& frame) {
    constexpr uint8_t kStart[] = {0, 0, 1};
    std::vector<Driver::Part> parts;
    std::vector<DXVA_Slice_HEVC_Short> list;
    size_t at = 0;
    for (const auto& slice : frame.slices) {
      parts.push_back({kStart, sizeof(kStart)});
      parts.push_back({frame.data.data() + slice.begin, slice.size});
      DXVA_Slice_HEVC_Short about = {};
      about.BSNALunitDataLocation = static_cast<UINT>(at);
      about.SliceBytesInBuffer = static_cast<UINT>(sizeof(kStart) + slice.size);
      at += about.SliceBytesInBuffer;
      list.push_back(about);
    }
    // The zeros at the end belong to the last one.
    list.back().SliceBytesInBuffer += static_cast<UINT>(driver_.PutCompressed(parts) - at);
    driver_.Put(D3D11_VIDEO_DECODER_BUFFER_SLICE_CONTROL, list.data(),
                list.size() * sizeof(list[0]));
  }

  Driver driver_{D3D11_DECODER_PROFILE_HEVC_VLD_MAIN};
  // Which pictures the driver has that are still needed.
  std::vector<std::optional<int32_t>> orders_;
  UINT number_ = 0;
};

}  // namespace

std::unique_ptr<Decoder> OpenDecoder() { return std::make_unique<DecoderImpl>(); }

}  // namespace hw_watch::h265
