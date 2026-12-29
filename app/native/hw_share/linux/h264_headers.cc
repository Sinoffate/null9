#include "h264_headers.h"

namespace hw_share {

namespace {

class Writer {
 public:
  void Bit(bool bit) {
    if (bits_ % 8 == 0) bytes_.push_back(0);
    if (bit) bytes_.back() |= static_cast<uint8_t>(0x80 >> (bits_ % 8));
    ++bits_;
  }

  void Bits(uint32_t value, int count) {
    for (int i = count - 1; i >= 0; --i) Bit(value >> i & 1);
  }

  // ue(v)
  void Number(uint32_t value) {
    int length = 0;
    while ((value + 1) >> (length + 1)) ++length;
    Bits(0, length);
    Bits(value + 1, length + 1);
  }

  // se(v)
  void Signed(int value) {
    Number(value > 0 ? 2 * static_cast<uint32_t>(value) - 1 : 2 * static_cast<uint32_t>(-value));
  }

  // rbsp_trailing_bits()
  void End() {
    Bit(true);
    while (bits_ % 8) Bit(false);
  }

  // Appends this as a part of the stream, whose first byte is `head`.
  void PutInto(Header* header, uint8_t head) const {
    auto& to = header->data;
    to.insert(to.end(), {0, 0, 0, 1, head});
    int zeros = 0;
    for (const uint8_t byte : bytes_) {
      if (zeros >= 2 && byte <= 3) {
        to.push_back(3);
        zeros = 0;
      }
      to.push_back(byte);
      zeros = byte ? 0 : zeros + 1;
    }
    header->bits = to.size() * 8 - (8 - bits_ % 8) % 8;
  }

 private:
  std::vector<uint8_t> bytes_;
  size_t bits_ = 0;
};

constexpr int kSquare = 1;
constexpr int kBt709 = 1;
constexpr int kSmpte170M = 6;
constexpr int kUnspecifiedFormat = 5;

void WriteVui(Writer* to, const H264Settings& settings) {
  to->Bit(true);           // aspect_ratio_info_present_flag
  to->Bits(kSquare, 8);  // aspect_ratio_idc
  to->Bit(false);          // overscan_info_present_flag
  to->Bit(true);           // video_signal_type_present_flag
  to->Bits(kUnspecifiedFormat, 3);
  to->Bit(false);  // video_full_range_flag
  to->Bit(true);   // colour_description_present_flag
  // As NVENC's settings have it.
  to->Bits(kBt709, 8);
  to->Bits(kBt709, 8);
  to->Bits(kSmpte170M, 8);
  to->Bit(false);  // chroma_loc_info_present_flag
  to->Bit(true);   // timing_info_present_flag
  to->Bits(1, 32);
  to->Bits(static_cast<uint32_t>(settings.frame_rate) * 2, 32);
  to->Bit(false);  // fixed_frame_rate_flag
  to->Bit(false);  // nal_hrd_parameters_present_flag
  to->Bit(false);  // vcl_hrd_parameters_present_flag
  to->Bit(false);  // pic_struct_present_flag
  // Without this, some decoders hold pictures back in case their order changes.
  to->Bit(true);  // bitstream_restriction_flag
  to->Bit(true);  // motion_vectors_over_pic_boundaries_flag
  to->Number(0);  // max_bytes_per_pic_denom
  to->Number(0);  // max_bits_per_mb_denom
  to->Number(15);  // log2_max_mv_length_horizontal
  to->Number(15);  // log2_max_mv_length_vertical
  to->Number(0);  // max_num_reorder_frames
  to->Number(1);  // max_dec_frame_buffering
}

}  // namespace

int LevelOf(const H264Settings& settings) {
  // From table A-1, for the High profile's bitrates or lower ones.
  struct Level {
    int number;
    int64_t blocks_a_second;
    int blocks;
    int kbps;
  };
  constexpr Level kLevels[] = {
      {31, 108000, 3600, 14000},    {32, 216000, 5120, 20000},    {40, 245760, 8192, 20000},
      {42, 522240, 8704, 50000},    {50, 589824, 22080, 135000},  {51, 983040, 36864, 240000},
      {52, 2073600, 36864, 240000},
  };
  const int blocks = (settings.width + 15) / 16 * ((settings.height + 15) / 16);
  for (const Level& level : kLevels) {
    if (blocks <= level.blocks && settings.kbps <= level.kbps &&
        static_cast<int64_t>(blocks) * settings.frame_rate <= level.blocks_a_second) {
      return level.number;
    }
  }
  return 52;
}

Header ParameterSets(const H264Settings& settings, int level) {
  Header header = {};
  const int across = (settings.width + 15) / 16;
  const int down = (settings.height + 15) / 16;
  const int crop_right = (across * 16 - settings.width) / 2;
  const int crop_bottom = (down * 16 - settings.height) / 2;

  Writer sequence;
  sequence.Bits(settings.is_high ? 100 : 66, 8);
  // constraint_set0_flag and constraint_set1_flag make Baseline the constrained kind.
  sequence.Bits(settings.is_high ? 0 : 0xC0, 8);
  sequence.Bits(static_cast<uint32_t>(level), 8);
  sequence.Number(0);  // seq_parameter_set_id
  if (settings.is_high) {
    sequence.Number(1);    // chroma_format_idc, 4:2:0
    sequence.Number(0);    // bit_depth_luma_minus8
    sequence.Number(0);    // bit_depth_chroma_minus8
    sequence.Bit(false);  // qpprime_y_zero_transform_bypass_flag
    sequence.Bit(false);  // seq_scaling_matrix_present_flag
  }
  sequence.Number(kLog2MaxFrameNum - 4);
  // The order of the pictures is that of the frames.
  sequence.Number(2);   // pic_order_cnt_type
  sequence.Number(1);   // max_num_ref_frames
  sequence.Bit(false);  // gaps_in_frame_num_value_allowed_flag
  sequence.Number(static_cast<uint32_t>(across - 1));
  sequence.Number(static_cast<uint32_t>(down - 1));
  sequence.Bit(true);  // frame_mbs_only_flag
  sequence.Bit(true);  // direct_8x8_inference_flag
  const bool is_cropped = crop_right || crop_bottom;
  sequence.Bit(is_cropped);
  if (is_cropped) {
    sequence.Number(0);
    sequence.Number(static_cast<uint32_t>(crop_right));
    sequence.Number(0);
    sequence.Number(static_cast<uint32_t>(crop_bottom));
  }
  sequence.Bit(true);  // vui_parameters_present_flag
  WriteVui(&sequence, settings);
  sequence.End();
  sequence.PutInto(&header, 0x67);

  Writer picture;
  picture.Number(0);               // pic_parameter_set_id
  picture.Number(0);               // seq_parameter_set_id
  picture.Bit(settings.is_high);  // entropy_coding_mode_flag
  picture.Bit(false);             // bottom_field_pic_order_in_frame_present_flag
  picture.Number(0);               // num_slice_groups_minus1
  picture.Number(0);               // num_ref_idx_l0_default_active_minus1
  picture.Number(0);               // num_ref_idx_l1_default_active_minus1
  picture.Bit(false);             // weighted_pred_flag
  picture.Bits(0, 2);             // weighted_bipred_idc
  picture.Signed(kInitialQp - 26);
  picture.Signed(0);    // pic_init_qs_minus26
  picture.Signed(0);    // chroma_qp_index_offset
  picture.Bit(true);   // deblocking_filter_control_present_flag
  picture.Bit(false);  // constrained_intra_pred_flag
  picture.Bit(false);  // redundant_pic_cnt_present_flag
  if (settings.is_high) {
    picture.Bit(true);   // transform_8x8_mode_flag
    picture.Bit(false);  // pic_scaling_matrix_present_flag
    picture.Signed(0);    // second_chroma_qp_index_offset
  }
  picture.End();
  picture.PutInto(&header, 0x68);
  return header;
}

Header SliceHeader(const H264Settings& settings, bool is_key, uint32_t frame_num,
                   uint32_t idr_pic_id) {
  Writer slice;
  slice.Number(0);               // first_mb_in_slice
  slice.Number(is_key ? 7 : 5);  // slice_type, all slices are I or P
  slice.Number(0);               // pic_parameter_set_id
  slice.Bits(frame_num, kLog2MaxFrameNum);
  if (is_key) {
    slice.Number(idr_pic_id);
  } else {
    slice.Bit(false);  // num_ref_idx_active_override_flag
    slice.Bit(false);  // ref_pic_list_modification_flag_l0
  }
  // dec_ref_pic_marking()
  if (is_key) {
    slice.Bit(false);  // no_output_of_prior_pics_flag
    slice.Bit(false);  // long_term_reference_flag
  } else {
    slice.Bit(false);  // adaptive_ref_pic_marking_mode_flag
    if (settings.is_high) slice.Number(0);  // cabac_init_idc
  }
  slice.Signed(0);  // slice_qp_delta
  slice.Number(0);  // disable_deblocking_filter_idc
  slice.Signed(0);  // slice_alpha_c0_offset_div2
  slice.Signed(0);  // slice_beta_offset_div2
  Header header = {};
  slice.PutInto(&header, is_key ? 0x65 : 0x61);
  return header;
}

}  // namespace hw_share
