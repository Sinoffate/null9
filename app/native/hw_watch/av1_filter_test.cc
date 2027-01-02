// Checks the AV1 filter with real streams and with changed ones, on any system.
//
// av1-filter-test <folder "streams"> <folder for what the filter read>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <functional>
#include <iterator>
#include <string>
#include <vector>

#include "av1_filter.h"
#include "av1_units.h"

namespace {

using hw_watch::Verdict;
using hw_watch::av1::Filter;
using hw_watch::av1::SafeFrame;
using Bytes = std::vector<uint8_t>;

int problems = 0;

void Expect(bool is_right, const std::string& what) {
  if (is_right) return;
  ++problems;
  std::printf("WRONG: %s\n", what.c_str());
}

std::vector<Bytes> Read(const std::filesystem::path& path) {
  std::ifstream file(path, std::ios::binary);
  const Bytes data{std::istreambuf_iterator<char>(file), {}};
  std::vector<Bytes> frames;
  for (const auto& [frame, size] : Av1FramesOf(data.data(), data.size())) {
    frames.emplace_back(frame, frame + size);
  }
  Expect(frames.size() > 1, "reading " + path.string());
  return frames;
}

Verdict Pass(Filter* filter, const Bytes& frame, SafeFrame* safe = nullptr) {
  SafeFrame unused;
  return filter->Pass(frame.data(), frame.size(), safe ? safe : &unused);
}

Bytes Joined(const Bytes& a, const Bytes& b) {
  Bytes both = a;
  both.insert(both.end(), b.begin(), b.end());
  return both;
}

// Each unit of a frame, with its first byte and its length.
std::vector<Bytes> UnitsOf(const Bytes& frame) {
  std::vector<Bytes> units;
  for (size_t at = 0; at < frame.size();) {
    const size_t start = at++;
    const auto length = null9::av1::ReadLength({frame.data(), frame.size()}, &at);
    at += *length;
    units.emplace_back(frame.begin() + static_cast<std::ptrdiff_t>(start),
                       frame.begin() + static_cast<std::ptrdiff_t>(at));
  }
  return units;
}

// What the filter read, with the names of the specification. compare_av1.py holds it against
// what ffmpeg reads.
void Print(const SafeFrame& frame, std::ofstream* out) {
  const auto& set = frame.sequence;
  const auto& picture = frame.picture;
  const auto put = [&](const std::string& name, int64_t value) {
    *out << name << '=' << value << ' ';
  };
  const auto list = [&](const std::string& name, const auto& values) {
    size_t i = 0;
    for (const auto value : values) put(name + "[" + std::to_string(i++) + "]", value);
  };
  put("max_frame_width_minus_1", set.width - 1);
  put("max_frame_height_minus_1", set.height - 1);
  put("use_128x128_superblock", set.has_large_blocks);
  put("enable_filter_intra", set.has_filter_intra);
  put("enable_intra_edge_filter", set.has_intra_edge_filter);
  put("enable_interintra_compound", set.has_interintra);
  put("enable_masked_compound", set.has_masks);
  put("enable_warped_motion", set.has_warped_motion);
  put("enable_dual_filter", set.has_dual_filter);
  put("enable_order_hint", set.order_bits > 0);
  put("order_hint_bits_minus_1", int64_t{set.order_bits} - 1);
  put("enable_jnt_comp", set.has_distance_weights);
  put("enable_ref_frame_mvs", set.has_earlier_motion);
  put("enable_superres", set.may_enlarge);
  put("enable_cdef", set.has_cdef);
  put("enable_restoration", set.has_restoration);
  put("separate_uv_delta_q", set.has_separate_colors);

  put("frame_type", picture.is_key ? 0 : 1);
  put("disable_cdf_update", picture.has_fixed_chances);
  put("disable_frame_end_update_cdf", picture.keeps_old_chances);
  put("allow_screen_content_tools", picture.has_screen_tools);
  put("force_integer_mv", picture.has_whole_steps);
  put("order_hint", picture.order);
  put("primary_ref_frame", picture.first_reference);
  put("refresh_frame_flags", picture.kept_in);
  list("ref_frame_idx", picture.references);
  put("allow_high_precision_mv", picture.has_fine_steps);
  put("is_filter_switchable", picture.interpolation == 4);
  put("interpolation_filter", picture.interpolation);
  put("is_motion_mode_switchable", picture.can_switch_motion);
  put("use_ref_frame_mvs", picture.uses_earlier_motion);
  for (size_t i = 0; i < picture.tile_widths.size(); ++i) {
    put("width_in_sbs_minus_1[" + std::to_string(i) + "]", picture.tile_widths[i] - 1);
  }
  for (size_t i = 0; i < picture.tile_heights.size(); ++i) {
    put("height_in_sbs_minus_1[" + std::to_string(i) + "]", picture.tile_heights[i] - 1);
  }
  put("context_update_tile_id", picture.tile_for_chances);
  put("base_q_idx", picture.quality);
  put("delta_q_y_dc.delta_q", picture.quality_y_dc);
  put("delta_q_u_dc.delta_q", picture.quality_u_dc);
  put("delta_q_u_ac.delta_q", picture.quality_u_ac);
  put("delta_q_v_dc.delta_q", picture.quality_v_dc);
  put("delta_q_v_ac.delta_q", picture.quality_v_ac);
  const auto& segments = picture.segments;
  put("segmentation_enabled", segments.is_on);
  put("segmentation_update_map", segments.has_new_map);
  put("segmentation_temporal_update", segments.has_map_from_earlier);
  put("segmentation_update_data", segments.has_new_values);
  for (size_t i = 0; i < segments.is_set.size(); ++i) {
    list("feature_enabled[" + std::to_string(i) + "]", segments.is_set[i]);
    list("feature_value[" + std::to_string(i) + "]", segments.value[i]);
  }
  put("delta_q_present", picture.changes_quality);
  put("delta_q_res", picture.quality_step);
  put("delta_lf_present", picture.changes_filter);
  put("delta_lf_res", picture.filter_step);
  put("delta_lf_multi", picture.changes_each_filter);
  list("loop_filter_level", picture.filter);
  put("loop_filter_sharpness", picture.filter_sharpness);
  put("loop_filter_delta_enabled", picture.has_filter_changes);
  put("loop_filter_delta_update", picture.has_new_filter_changes);
  list("loop_filter_ref_deltas", picture.filter_changes.by_reference);
  list("loop_filter_mode_deltas", picture.filter_changes.by_mode);
  put("cdef_damping_minus_3", picture.cdef_damping);
  put("cdef_bits", picture.cdef_bits);
  for (size_t i = 0; i < picture.cdef_y.size(); ++i) {
    const std::string place = "[" + std::to_string(i) + "]";
    put("cdef_y_pri_strength" + place, picture.cdef_y[i].primary);
    put("cdef_y_sec_strength" + place, picture.cdef_y[i].secondary);
    put("cdef_uv_pri_strength" + place, picture.cdef_uv[i].primary);
    put("cdef_uv_sec_strength" + place, picture.cdef_uv[i].secondary);
  }
  list("lr_type", picture.restoration);
  put("lr_unit_shift", int64_t{picture.restoration_size_y} - 6);
  put("lr_uv_shift", picture.restoration_size_y - picture.restoration_size_uv);
  put("tx_mode", picture.can_choose_transforms ? 2 : 1);
  put("reference_select", picture.has_two_references);
  put("skip_mode_present", picture.has_skip_mode);
  put("allow_warped_motion", picture.has_warped_motion);
  put("reduced_tx_set", picture.has_few_transforms);
  *out << '\n';
}

void CheckFine(const std::filesystem::path& path, const std::filesystem::path& out_folder) {
  const std::string name = path.filename().string();
  const auto frames = Read(path);
  std::ofstream out(out_folder / (name + ".txt"));
  Filter filter;
  size_t tiles = 0;
  for (size_t i = 0; i < frames.size(); ++i) {
    SafeFrame safe;
    if (Pass(&filter, frames[i], &safe) != Verdict::kGive) {
      Expect(false, name + ": frame " + std::to_string(i) + " has to pass");
      return;
    }
    Expect(safe.picture.is_key == (i == 0), name + ": only the first is a key frame");
    tiles = safe.tiles.size();
    // Everything up to the end belongs to the last tile.
    Expect(safe.tiles.back().data + safe.tiles.back().size == frames[i].data() + frames[i].size(),
           name + ": the tiles have to fill the frame");
    Print(safe, &out);
  }
  Expect(tiles == (name == "uneven.obu" ? 6u : name == "segments.obu" ? 4u : 1u),
         name + ": the number of tiles");

  // It has to begin with a key frame.
  Filter late;
  Expect(Pass(&late, frames[1]) == Verdict::kNeedsKeyFrame, name + ": begins in the middle");
  Expect(Pass(&late, frames[0]) == Verdict::kGive, name + ": begins later");
  Expect(Pass(&late, frames[1]) == Verdict::kGive, name + ": goes on");

  // Cut off anywhere, no frame gets through that lacks a tile, and none leads outside of it.
  for (size_t size = 0; size < frames[0].size(); ++size) {
    Filter cut;
    Expect(Pass(&cut, {frames[0].begin(), frames[0].begin() + static_cast<std::ptrdiff_t>(size)}) !=
               Verdict::kGive,
           name + ": cut off after " + std::to_string(size) + " bytes");
  }
}

void CheckRefused(const std::filesystem::path& path) {
  Filter filter;
  bool is_refused = false;
  for (const Bytes& frame : Read(path)) {
    const Verdict verdict = Pass(&filter, frame);
    Expect(!is_refused || verdict == Verdict::kUnfit, "a refused stream has to stay so");
    is_refused = verdict == Verdict::kUnfit;
  }
  Expect(is_refused, path.filename().string() + " has to be refused");
}

void CheckUnits(const std::filesystem::path& streams) {
  const auto frames = Read(streams / "av1_fine" / "fast.obu");
  const auto units = UnitsOf(frames[0]);
  if (units.size() != 2) return Expect(false, "a key frame of two units");
  const Bytes& header = units[0];
  const Bytes& picture = units[1];

  const auto refuses = [&](const Bytes& frame, const std::string& what) {
    Filter filter;
    Expect(Pass(&filter, frame) == Verdict::kUnfit, what);
  };
  refuses(Joined(frames[0], picture), "two pictures in one frame");
  refuses(Joined(header, frames[0]), "two headers of the video");
  refuses(Joined(frames[0], header), "a header after the picture");
  refuses(header, "a header alone");
  for (int kind = 0; kind < 16; ++kind) {
    if (kind == 1 || kind == 3 || kind == 4 || kind == 6) continue;
    const Bytes other = {null9::av1::FirstByte(kind), 1, 0x80};
    refuses(Joined(other, frames[0]), "a unit of kind " + std::to_string(kind));
  }
  for (const int bit : {0, 1, 2, 7}) {
    Bytes changed = frames[0];
    changed[0] ^= 1 << bit;
    refuses(changed, "a first byte with bit " + std::to_string(bit) + " changed");
  }
  Bytes longer = header;
  ++longer[1];
  longer.push_back(1);
  refuses(Joined(longer, picture), "something after the end of the header");

  Filter filter;
  Expect(Pass(&filter, picture) == Verdict::kNeedsKeyFrame, "a picture without a header");
  Expect(Pass(&filter, frames[0]) == Verdict::kGive, "the same with its header");
  Expect(Pass(&filter, picture) == Verdict::kGive, "a key frame can do without it later");
  // The same header again changes nothing. Another one needs a key frame.
  Expect(Pass(&filter, Joined(header, frames[1])) == Verdict::kGive, "the header once more");
  const Bytes other = UnitsOf(Read(streams / "av1_fine" / "rav1e.obu")[0])[0];
  Expect(Pass(&filter, Joined(other, frames[2])) == Verdict::kUnfit, "another header");

  // A frame that says what should be there shows when one got lost.
  const auto resilient = Read(streams / "av1_fine" / "resilient.obu");
  Filter lossy;
  Expect(Pass(&lossy, resilient[0]) == Verdict::kGive, "before the gap");
  Expect(Pass(&lossy, resilient[3]) == Verdict::kNeedsKeyFrame, "after the gap");
  Expect(Pass(&lossy, resilient[1]) == Verdict::kNeedsKeyFrame, "until the next key frame");
  Expect(Pass(&lossy, resilient[0]) == Verdict::kGive, "the next key frame");
}

}  // namespace

int main(int count, char** arguments) {
  if (count != 3) return 2;
  const std::filesystem::path streams = arguments[1];
  for (const auto& entry : std::filesystem::directory_iterator(streams / "av1_fine")) {
    CheckFine(entry.path(), arguments[2]);
  }
  for (const auto& entry : std::filesystem::directory_iterator(streams / "av1_refused")) {
    CheckRefused(entry.path());
  }
  // What the gate in the app refuses, too.
  const auto samples = streams / ".." / ".." / "av1_frames" / "samples";
  for (const char* name : {"bad_full_colors", "bad_gray", "bad_hidden_frames", "bad_ten_bits",
                           "bad_too_wide"}) {
    CheckRefused(samples / (std::string(name) + ".obu"));
  }
  CheckUnits(streams);
  if (problems == 0) std::printf("The AV1 filter is right\n");
  return problems ? 1 : 0;
}
