// Tests that av1_steps.h changes frames of AV1 only, with stand-ins for WebRTC's own headers and
// for the encryption.
#include "av1_steps.h"

#include <cstdio>
#include <fstream>
#include <iterator>

namespace {

using null9::Av1Steps;
using Data = std::vector<uint8_t>;
using FramePointer = std::unique_ptr<webrtc::TransformableFrameInterface>;

int problems = 0;

void Expect(bool is_right, const std::string& what) {
  if (is_right) return;
  ++problems;
  std::printf("WRONG: %s\n", what.c_str());
}

// Counts how often its bytes are set, so that nothing can be changed and changed back.
class Frame : public webrtc::TransformableVideoFrameInterface {
 public:
  Frame(std::string type, Data data, bool is_key, uint32_t ssrc)
      : type_(std::move(type)), data_(std::move(data)), is_key_(is_key), ssrc_(ssrc) {}
  std::span<const uint8_t> GetData() const override { return data_; }
  void SetData(std::span<const uint8_t> data) override {
    data_ = Data(data.begin(), data.end());
    ++changes;
  }
  uint32_t GetSsrc() const override { return ssrc_; }
  std::string GetMimeType() const override { return type_; }
  bool IsKeyFrame() const override { return is_key_; }

  int changes = 0;

 private:
  const std::string type_;
  Data data_;
  const bool is_key_;
  const uint32_t ssrc_;
};

// In place of the encryption. It flips all bits, and notes what it got.
class Crypt : public webrtc::FrameTransformerInterface {
 public:
  void Transform(FramePointer frame) override {
    Data data(frame->GetData().begin(), frame->GetData().end());
    got.push_back(data);
    for (uint8_t& byte : data) byte = static_cast<uint8_t>(~byte);
    const auto one = next_of.find(frame->GetSsrc());
    frame->SetData(data);
    (one == next_of.end() ? next : one->second)->OnTransformedFrame(std::move(frame));
  }
  void RegisterTransformedFrameCallback(
      webrtc::scoped_refptr<webrtc::TransformedFrameCallback> callback) override {
    next = callback;
  }
  void RegisterTransformedFrameSinkCallback(
      webrtc::scoped_refptr<webrtc::TransformedFrameCallback> callback, uint32_t ssrc) override {
    next_of[ssrc] = callback;
  }
  void UnregisterTransformedFrameCallback() override { next = nullptr; }
  void UnregisterTransformedFrameSinkCallback(uint32_t ssrc) override { next_of.erase(ssrc); }

  std::vector<Data> got;
  webrtc::scoped_refptr<webrtc::TransformedFrameCallback> next;
  std::map<uint32_t, webrtc::scoped_refptr<webrtc::TransformedFrameCallback>> next_of;
};

class End : public webrtc::TransformedFrameCallback {
 public:
  void OnTransformedFrame(FramePointer frame) override {
    changes = static_cast<Frame*>(frame.get())->changes;
    got.emplace_back(frame->GetData().begin(), frame->GetData().end());
  }
  std::vector<Data> got;
  int changes = 0;
};

Data Flipped(Data data) {
  for (uint8_t& byte : data) byte = static_cast<uint8_t>(~byte);
  return data;
}

FramePointer Make(const std::string& type, const Data& data, bool is_key = true,
                  uint32_t ssrc = 1) {
  return std::make_unique<Frame>(type, data, is_key, ssrc);
}

void TestOtherFormats() {
  // The last ones look like what we do to AV1, or are named nearly like it.
  const std::vector<Data> all = {{}, {0}, Data(3000, 7), {0, 0, 0, 1, 0x65, 1, 2},
                                 {0x32, 4, 0x30, 7, 8, 9}, {0x0a, 1, 0, 0x32, 3, 0x10, 7, 8}};
  for (const char* type : {"video/H264", "video/H265", "video/VP8", "video/VP9", "audio/opus",
                           "video/AV1X", "video/AV", "audio/AV1", ""}) {
    for (const bool sends : {true, false}) {
      for (const bool is_key : {true, false}) {
        for (const Data& data : all) {
          Crypt crypt;
          End end;
          Av1Steps steps(&crypt, sends);
          steps.RegisterTransformedFrameCallback(&end);
          steps.Transform(Make(type, data, is_key));
          Expect(crypt.got == std::vector<Data>{data}, std::string(type) + " before encryption");
          Expect(end.got == std::vector<Data>{Flipped(data)}, std::string(type) + " after it");
          Expect(end.changes == 1, std::string(type) + " may only be changed by the encryption");
        }
      }
    }
  }
}

// The first frame of a file, without the unit that marks where it begins.
Data FirstFrame() {
  std::ifstream file(SAMPLES "good_svt.obu", std::ios::binary);
  const Data data((std::istreambuf_iterator<char>(file)), {});
  for (size_t i = 2; i + 1 < data.size(); ++i) {
    if (data[i] == 0x12 && data[i + 1] == 0) return Data(data.begin() + 2, data.begin() + i);
  }
  return {};
}

void TestAv1() {
  const Data video = FirstFrame();
  Expect(!video.empty(), "the sample has to have frames");
  // Both ways of writing it are in use.
  for (const char* type : {"video/AV1", "video/av1"}) {
    Crypt crypt;
    End sent;
    Av1Steps sender(&crypt, true);
    sender.RegisterTransformedFrameSinkCallback(&sent, 1);
    sender.Transform(Make(type, video));
    const Data encrypted = Flipped(video);
    Expect(crypt.got == std::vector<Data>{video}, "the encryption gets the frame as it is");
    Expect(sent.got == std::vector<Data>{null9::Wrap({encrypted.data(), encrypted.size()}, true)},
           "what goes out is the encrypted frame, wrapped");

    Crypt decrypt;
    End shown;
    Av1Steps receiver(&decrypt, false);
    receiver.RegisterTransformedFrameSinkCallback(&shown, 1);
    receiver.Transform(Make(type, sent.got[0]));
    Expect(decrypt.got == std::vector<Data>{encrypted}, "the decryption gets what was encrypted");
    Expect(shown.got == std::vector<Data>{video}, "the frame comes out as it went in");

    receiver.Transform(Make(type, encrypted));
    Expect(decrypt.got.size() == 1, "a frame that is not wrapped must not be decrypted");
    const Data other = {1, 2, 3, 4};
    receiver.Transform(Make(type, null9::Wrap({other.data(), other.size()}, true)));
    Expect(shown.got.size() == 1, "what the gate refuses must not be shown");

    receiver.UnregisterTransformedFrameSinkCallback(1);
    Expect(decrypt.next_of.empty(), "nothing may be left after the end");
  }
}

}  // namespace

int main() {
  TestOtherFormats();
  TestAv1();
  std::printf(problems ? "%d things are wrong.\n" : "Everything is right.\n", problems);
  return problems ? 1 : 0;
}
