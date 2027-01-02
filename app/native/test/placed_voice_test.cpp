// Tests placed_voice.h. README.md of the app says how to run it.
#include "../placed_voice.h"

#include <cstdio>
#include <vector>

namespace {

constexpr int kRate = 48000;
constexpr int kPiece = 480;
int failures = 0;

void Expect(bool is_right, const char* what) {
  if (is_right)
    return;
  std::printf("Wrong: %s\n", what);
  failures++;
}

// A tone in both channels, that goes on over any number of pieces.
class Tone {
 public:
  Tone(double hertz, double level) : hertz_(hertz), level_(level) {}
  std::vector<int16_t> Next() {
    std::vector<int16_t> sound(2 * kPiece);
    for (int i = 0; i < kPiece; i++, at_++) {
      sound[2 * i] = sound[2 * i + 1] = static_cast<int16_t>(
          level_ * std::sin(2 * 3.14159265358979 * hertz_ * at_ / kRate));
    }
    return sound;
  }

 private:
  double hertz_, level_;
  int at_ = 0;
};

double Strength(const std::vector<int16_t>& sound, int ear) {
  double sum = 0;
  for (size_t i = ear; i < sound.size(); i += 2)
    sum += static_cast<double>(sound[i]) * sound[i];
  return std::sqrt(sum / (sound.size() / 2));
}

// The largest step between two samples of one ear.
int LargestStep(const std::vector<int16_t>& sound, int ear) {
  int largest = 0;
  for (size_t i = ear + 2; i < sound.size(); i += 2)
    largest = (std::max)(largest, std::abs(sound[i] - sound[i - 2]));
  return largest;
}

std::vector<int16_t> Settled(null9::PlacedVoice& voice, Tone& tone) {
  std::vector<int16_t> sound;
  for (int i = 0; i < 5; i++) {
    sound = tone.Next();
    voice.Change(sound.data(), kPiece, kRate);
  }
  return sound;
}

void TestSides() {
  for (const int side : {-1, 1}) {
    null9::PlacedVoice voice;
    voice.Place(85.f * side);
    Tone tone(2500, 8000);
    const auto sound = Settled(voice, tone);
    const int near_ear = side < 0 ? 0 : 1;
    Expect(Strength(sound, near_ear) > 2 * Strength(sound, 1 - near_ear),
           "high tones are louder in the near ear");
  }
  null9::PlacedVoice voice;
  voice.Place(0);
  Tone tone(1000, 8000);
  const auto sound = Settled(voice, tone);
  bool is_same = true;
  for (int i = 0; i < kPiece; i++)
    is_same = is_same && sound[2 * i] == sound[2 * i + 1];
  Expect(is_same, "both ears hear the same from the middle");
}

void TestWay() {
  // One loud sample reaches the far ear 0.65 ms later, which is 31 samples.
  null9::PlacedVoice voice;
  voice.Place(-85);
  std::vector<int16_t> sound(2 * kPiece);
  voice.Change(sound.data(), kPiece, kRate);
  sound[200] = sound[201] = 20000;
  voice.Change(sound.data(), kPiece, kRate);
  const auto first = [&](int ear) {
    int i = 0;
    while (i < kPiece && std::abs(sound[2 * i + ear]) < 100)
      i++;
    return i;
  };
  const int later = first(1) - first(0);
  Expect(first(0) == 100, "the near ear hears it at once");
  Expect(later >= 29 && later <= 32, "the far ear hears it later");
}

void TestLeftAlone() {
  null9::PlacedVoice voice;
  Tone tone(700, 9000);
  auto sound = tone.Next();
  sound[7] = 1234;
  const auto before = sound;
  voice.Change(sound.data(), kPiece, kRate);
  Expect(sound == before, "a voice without a place stays as it is");

  // Writing to this would end the test.
  static const int16_t shared[2 * kPiece] = {};
  voice.Place(40);
  Settled(voice, tone);
  voice.Change(const_cast<int16_t*>(shared), kPiece, kRate);

  voice.Stop();
  Settled(voice, tone);
  sound = tone.Next();
  const auto original = sound;
  voice.Change(sound.data(), kPiece, kRate);
  Expect(sound == original, "a voice that lost its place is as before");
}

void TestNoClicks() {
  null9::PlacedVoice voice;
  Tone tone(300, 12000);
  std::vector<int16_t> all;
  const float places[] = {-85, 85, 0, 1000, -30, 1000};
  for (const float place : places) {
    if (place == 1000)
      voice.Stop();
    else
      voice.Place(place);
    for (int i = 0; i < 4; i++) {
      auto sound = tone.Next();
      voice.Change(sound.data(), kPiece, kRate);
      all.insert(all.end(), sound.begin(), sound.end());
    }
  }
  // The tone itself moves by 471 for each sample, and a little more near the ear.
  Expect(LargestStep(all, 0) < 650, "no click on the left");
  Expect(LargestStep(all, 1) < 650, "no click on the right");
}

void TestLoudest() {
  null9::PlacedVoice voice;
  voice.Place(-85);
  Tone tone(6000, 32000);
  const auto sound = Settled(voice, tone);
  bool turns_over = false;
  for (size_t i = 2; i < sound.size(); i += 2)
    turns_over = turns_over || (sound[i - 2] > 32000 && sound[i] < -32000);
  Expect(!turns_over, "the loudest sound does not turn over");
}

}  // namespace

int main() {
  TestSides();
  TestWay();
  TestLeftAlone();
  TestNoClicks();
  TestLoudest();
  if (failures == 0)
    std::printf("Everything is right.\n");
  return failures == 0 ? 0 : 1;
}
