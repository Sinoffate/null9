// The values of a frame in the form that every driver takes: Microsoft's "DirectX Video
// Acceleration Specification for AV1 Video Coding". The driver gets no header of AV1, only these.
#pragma once

#include <windows.h>

#include <d3d9.h>
#include <dxva.h>

#include <array>
#include <cstddef>
#include <cstdint>

#include "av1_filter.h"

namespace hw_watch::av1 {

constexpr uint8_t kNoPicture = 0xff;

// Which picture of the card is in each of the decoder's places.
using Places = std::array<uint8_t, kPlaces>;

// `place` is where the card puts the new picture.
inline DXVA_PicParams_AV1 Describe(const SafeFrame& frame, uint8_t place, const Places& places) {
  const Sequence& sequence = frame.sequence;
  const Picture& picture = frame.picture;
  const auto to_byte = [](uint32_t value) { return static_cast<UCHAR>(value); };
  const auto with_sign = [](int32_t value) { return static_cast<CHAR>(value); };
  DXVA_PicParams_AV1 all = {};
  all.width = all.max_width = sequence.width;
  all.height = all.max_height = sequence.height;
  all.CurrPicTextureIndex = place;
  all.superres_denom = 8;  // As large as it is.
  all.bitdepth = 8;
  all.seq_profile = 0;

  all.tiles.cols = static_cast<UCHAR>(picture.tile_widths.size());
  all.tiles.rows = static_cast<UCHAR>(picture.tile_heights.size());
  all.tiles.context_update_id = static_cast<USHORT>(picture.tile_for_chances);
  for (size_t i = 0; i < picture.tile_widths.size(); ++i) {
    all.tiles.widths[i] = picture.tile_widths[i];
  }
  for (size_t i = 0; i < picture.tile_heights.size(); ++i) {
    all.tiles.heights[i] = picture.tile_heights[i];
  }

  all.coding.use_128x128_superblock = sequence.has_large_blocks;
  all.coding.intra_edge_filter = sequence.has_intra_edge_filter;
  all.coding.interintra_compound = sequence.has_interintra;
  all.coding.masked_compound = sequence.has_masks;
  all.coding.warped_motion = picture.has_warped_motion;
  all.coding.dual_filter = sequence.has_dual_filter;
  all.coding.jnt_comp = sequence.has_distance_weights;
  all.coding.screen_content_tools = picture.has_screen_tools;
  // A key frame has no movement, and counts as if it had only whole steps.
  all.coding.integer_mv = picture.is_key || picture.has_whole_steps;
  all.coding.cdef = sequence.has_cdef;
  all.coding.restoration = sequence.has_restoration;
  all.coding.high_precision_mv = picture.has_fine_steps;
  all.coding.switchable_motion_mode = picture.can_switch_motion;
  all.coding.filter_intra = sequence.has_filter_intra;
  all.coding.disable_frame_end_update_cdf = picture.keeps_old_chances;
  all.coding.disable_cdf_update = picture.has_fixed_chances;
  all.coding.reference_mode = picture.has_two_references;
  all.coding.skip_mode = picture.has_skip_mode;
  all.coding.reduced_tx_set = picture.has_few_transforms;
  all.coding.tx_mode = picture.can_choose_transforms ? 2 : 1;
  all.coding.use_ref_frame_mvs = picture.uses_earlier_motion;
  all.coding.enable_ref_frame_mvs = sequence.has_earlier_motion;
  all.coding.reference_frame_update = 1;

  all.format.frame_type = picture.is_key ? 0 : 1;
  all.format.show_frame = 1;
  all.format.showable_frame = !picture.is_key;
  all.format.subsampling_x = 1;
  all.format.subsampling_y = 1;

  all.primary_ref_frame = to_byte(picture.first_reference);
  all.order_hint = to_byte(picture.order);
  all.order_hint_bits = to_byte(sequence.order_bits);

  for (size_t i = 0; i < kPlaces; ++i) {
    all.RefFrameMapTextureIndex[i] = picture.is_key ? kNoPicture : places[i];
  }
  for (size_t i = 0; i < kReferences; ++i) {
    DXVA_PicEntry_AV1& reference = all.frame_refs[i];
    // The picture as a whole doesn't move: each point stays where it is.
    reference.wmmat[2] = reference.wmmat[5] = 1 << 16;
    reference.Index = picture.is_key ? kNoPicture : picture.references[i];
    if (picture.is_key) continue;
    reference.width = sequence.width;
    reference.height = sequence.height;
  }

  all.loop_filter.filter_level[0] = picture.filter[0];
  all.loop_filter.filter_level[1] = picture.filter[1];
  all.loop_filter.filter_level_u = picture.filter[2];
  all.loop_filter.filter_level_v = picture.filter[3];
  all.loop_filter.sharpness_level = to_byte(picture.filter_sharpness);
  all.loop_filter.mode_ref_delta_enabled = picture.has_filter_changes;
  all.loop_filter.mode_ref_delta_update = picture.has_new_filter_changes;
  all.loop_filter.delta_lf_multi = picture.changes_each_filter;
  all.loop_filter.delta_lf_present = picture.changes_filter;
  all.loop_filter.delta_lf_res = to_byte(picture.filter_step);
  for (size_t i = 0; i < picture.filter_changes.by_reference.size(); ++i) {
    all.loop_filter.ref_deltas[i] = picture.filter_changes.by_reference[i];
  }
  for (size_t i = 0; i < picture.filter_changes.by_mode.size(); ++i) {
    all.loop_filter.mode_deltas[i] = picture.filter_changes.by_mode[i];
  }
  // The header counts them as none, any, Wiener and self-guided, and drivers have "any" last.
  constexpr UCHAR kRestorations[] = {0, 3, 1, 2};
  for (size_t i = 0; i < picture.restoration.size(); ++i) {
    all.loop_filter.frame_restoration_type[i] = kRestorations[picture.restoration[i]];
    all.loop_filter.log2_restoration_unit_size[i] = static_cast<USHORT>(
        i == 0 ? picture.restoration_size_y : picture.restoration_size_uv);
  }

  all.quantization.delta_q_present = picture.changes_quality;
  all.quantization.delta_q_res = to_byte(picture.quality_step) & 3;
  all.quantization.base_qindex = to_byte(picture.quality);
  all.quantization.y_dc_delta_q = with_sign(picture.quality_y_dc);
  all.quantization.u_dc_delta_q = with_sign(picture.quality_u_dc);
  all.quantization.v_dc_delta_q = with_sign(picture.quality_v_dc);
  all.quantization.u_ac_delta_q = with_sign(picture.quality_u_ac);
  all.quantization.v_ac_delta_q = with_sign(picture.quality_v_ac);
  // No tables.
  all.quantization.qm_y = all.quantization.qm_u = all.quantization.qm_v = 0xff;

  all.cdef.damping = to_byte(picture.cdef_damping) & 3;
  all.cdef.bits = to_byte(picture.cdef_bits) & 3;
  for (size_t i = 0; i < picture.cdef_y.size(); ++i) {
    all.cdef.y_strengths[i].primary = picture.cdef_y[i].primary & 63;
    all.cdef.y_strengths[i].secondary = picture.cdef_y[i].secondary & 3;
    all.cdef.uv_strengths[i].primary = picture.cdef_uv[i].primary & 63;
    all.cdef.uv_strengths[i].secondary = picture.cdef_uv[i].secondary & 3;
  }
  all.interp_filter = to_byte(picture.interpolation);

  const Segments& segments = picture.segments;
  all.segmentation.enabled = segments.is_on;
  all.segmentation.update_map = segments.has_new_map;
  all.segmentation.update_data = segments.has_new_values;
  all.segmentation.temporal_update = segments.has_map_from_earlier;
  for (size_t i = 0; i < kSegments; ++i) {
    for (size_t j = 0; j < kSegmentValues; ++j) {
      if (!segments.is_set[i][j]) continue;
      all.segmentation.feature_mask[i].mask |= static_cast<UCHAR>(1 << j);
      all.segmentation.feature_data[i][j] = segments.value[i][j];
    }
  }
  // StatusReportFeedbackNumber stays 0. Nothing here asks the driver for reports, and with a
  // number, some of NVIDIA's decode wrongly.
  return all;
}

}  // namespace hw_watch::av1
