// Tests of the parts that need neither a sound card nor a network.
#include <cstdio>
#include <iostream>
#include <random>

#include "code.hpp"
#include "jam.hpp"
#include "link.hpp"

namespace {

int failed = 0;
void check(bool good, const char *what) {
  if (good) return;
  std::cerr << "FAILED: " << what << std::endl;
  failed++;
}

Code example() {
  Code code;
  for (size_t i = 0; i < 32; i++) code.fingerprint[i] = static_cast<uint8_t>(i * 7);
  code.name = "aB3+";
  code.password = "abcdefghijklmnopqrstuv";
  Address four, six;
  four.bytes = {203, 0, 113, 7};
  four.port = 50000;
  four.public_ = true;
  six.six = true;
  six.bytes = {0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1};
  six.port = 50001;
  code.addresses = {four, six};
  return code;
}

void codes() {
  const Code code = example();
  const std::string text = write_code(code);
  check(read_code(text) == code, "a code comes back as it was");
  check(read_code("  " + text.substr(0, 40) + "\r\n " + text.substr(40) + "\n") == code, "a chat may break a code");
  check(!read_code("") && !read_code("jam1.") && !read_code("hello") && !read_code(std::string(5000, 'A')), "no code at all");
  for (size_t i = 5; i < text.size() - 1; i++) {
    std::string wrong = text;
    wrong[i] = wrong[i] == 'A' ? 'B' : 'A';
    check(read_code(wrong) != code, "a wrong letter is found");
    check(!read_code(text.substr(0, i)), "a code that is cut off is found");
  }
  // These have a right checksum, as somebody who means harm would make them.
  const auto refused = [&](auto change, const char *what) {
    Code bad = example();
    change(bad);
    check(!read_code(write_code(bad)), what);
  };
  refused([](Code &c) { c.name = "a\r\nb"; }, "a new line in a name");
  refused([](Code &c) { c.password[3] = ' '; }, "a space in a password");
  refused([](Code &c) { c.password.resize(21); }, "a short password");
  refused([](Code &c) { c.name.clear(); }, "no name");
  refused([](Code &c) { c.addresses.clear(); }, "no address");
  refused([](Code &c) { c.addresses[0].bytes = {127, 0, 0, 1}; }, "this machine itself");
  refused([](Code &c) { c.addresses[0].bytes = {224, 0, 0, 251}; }, "a whole group of machines");
  refused([](Code &c) { c.addresses[0].bytes = {255, 255, 255, 255}; }, "everyone");
  refused([](Code &c) { c.addresses[1].bytes = {0xff, 0x02}; }, "a whole group with IPv6");
  refused([](Code &c) { c.addresses[1].bytes = {}; }, "any address");
  refused([](Code &c) { c.addresses[0].port = 53; }, "a port of a system service");
  // Whatever comes in, it is refused or a code that can be written again.
  std::mt19937 random(1);
  for (int i = 0; i < 200000; i++) {
    std::string any = "jam1.";
    for (size_t k = random() % 300; k; k--) any += code_detail::DIGITS[random() % 64];
    if (const auto got = read_code(any)) check(read_code(write_code(*got)) == got, "a strange code");
  }
}

// One player whose sound card runs `fast` times as fast as the sender's. Returns the wait at the end in ms.
double play(double fast, double jitter, double loss, Player &player, int still_at = -1) {
  int error = 0;
  OpusEncoder *encoder = opus_encoder_create(RATE, 2, OPUS_APPLICATION_RESTRICTED_LOWDELAY, &error);
  opus_encoder_ctl(encoder, OPUS_SET_BITRATE(256000));
  opus_encoder_ctl(encoder, OPUS_SET_VBR(0));
  std::mt19937 random(2);
  std::uniform_real_distribution<double> one(0, 1);
  std::array<float, FRAME * 2> frame;
  std::array<uint8_t, PACKED> packed;
  constexpr int BLOCK = 128;
  std::array<float, BLOCK * 2> out;
  double sum = 0, wrong = 0, last = 0;
  int64_t number = 0;
  std::vector<std::pair<double, std::pair<uint32_t, std::array<uint8_t, PACKED>>>> way;
  size_t taken = 0;
  for (int64_t block = 1; block * BLOCK < 60 * RATE; block++) {
    const double now = static_cast<double>(block * BLOCK) / RATE / fast;
    for (; static_cast<double>((number + 1) * FRAME) / RATE <= now; number++) {
      for (int i = 0; i < FRAME * 2; i++)
        frame[static_cast<size_t>(i)] = static_cast<float>(0.5 * std::sin(2 * std::numbers::pi * 440 * static_cast<double>(number * FRAME + i / 2) / RATE));
      if (opus_encode_float(encoder, frame.data(), FRAME, packed.data(), PACKED) != PACKED) check(false, "every packet has the same size");
      last = std::max(last, static_cast<double>((number + 1) * FRAME) / RATE + 0.015 + jitter * one(random));
      if (one(random) >= loss) way.push_back({last, {static_cast<uint32_t>(number), packed}});
    }
    for (; taken < way.size() && way[taken].first <= now; taken++) player.got(way[taken].second.first, way[taken].second.second.data());
    if (still_at > 0 && now > still_at && now < still_at + 0.3) continue;  // The machine stands still.
    player.pull(out.data(), BLOCK);
    if (now < 30) continue;
    // A pure tone fits its neighbours: x(n+1) + x(n-1) = 2 cos(w) x(n). A gap or a click does not.
    for (size_t i = 1; i + 1 < BLOCK; i++) {
      const double odd = out[2 * i + 2] + out[2 * i - 2] - 2 * std::cos(2 * std::numbers::pi * 440 / RATE) * out[2 * i];
      wrong += odd * odd;
      sum += out[2 * i] * out[2 * i];
    }
  }
  opus_encoder_destroy(encoder);
  check(sum > 0.05 * RATE * 25, "the tone is as loud as it was");
  check(wrong / sum < (loss > 0 ? 1e-3 : 1e-6), "the tone is clean");
  return player.wait * 1000.0 / RATE;
}

void playing() {
  // Without following the other clock, 0.02% makes 12 ms in this minute.
  for (const double fast : {1.0, 1.0002, 0.9998}) {
    Player player;
    check(play(fast, 0.002, 0, player) < 6, "a good network needs a short wait");
    check(player.gaps < 20 && player.jumps <= 1, "a good network has few gaps");
  }
  {
    Player player;
    play(1.0001, 0.002, 0.01, player);
    check(player.gaps > 150 && player.gaps < 350, "lost packets are counted");
  }
  {
    Player player;
    play(1, 0.002, 0, player, 10);
    check(player.jumps >= 1 && player.jumps <= 3, "it comes back after standing still");
  }
  Player player;
  std::array<uint8_t, PACKED> junk;
  std::mt19937 random(3);
  std::array<float, 256> out;
  for (int i = 0; i < 100000; i++) {  // A partner who sends anything at all.
    for (auto &byte : junk) byte = static_cast<uint8_t>(random());
    player.got(random() % 3 ? static_cast<uint32_t>(i) : static_cast<uint32_t>(random()), junk.data());
    player.pull(out.data(), 128);
  }
}

void level() {
  Jam jam([](const uint8_t *, size_t) {});
  std::mt19937 random(4);
  std::array<uint8_t, Jam::PACKET> packet;
  std::array<float, 256> out;
  const auto loudest = [&] {
    float most = 0;
    for (int i = 0; i < 2000; i++) {
      for (auto &byte : packet) byte = static_cast<uint8_t>(random());
      static uint32_t number = 0;
      put32(packet.data(), number++);
      jam.got(packet.data(), packet.size());
      jam.play(out.data(), 128);
      for (float s : out) most = std::max(most, std::abs(s));
    }
    return most;
  };
  check(loudest() == 0, "silent until the person sets a level");
  jam.level = 10;
  const float quiet = loudest();
  check(quiet > 0 && quiet <= 0.0101f, "never louder than the level");
  jam.level = 0;
  jam.play(out.data(), 128);
  check(loudest() == 0, "silent at once");
}

void measuring() {
  const auto sound = test_sound();
  std::vector<float> heard(24000);
  std::mt19937 random(5);
  std::normal_distribution<float> noise(0, 0.0005f);
  for (float &s : heard) s = noise(random);
  check(!find(heard, sound), "nothing is found in noise");
  for (size_t i = 0; i < sound.size(); i++) heard[1234 + i] -= 0.02f * sound[i];
  check(find(heard, sound) == 1234, "a quiet test sound is found, also upside down");
}

void connecting() {
  Link a("", 0), b("", 0);
  const auto code_a = a.own_code(), code_b = b.own_code();
  check(code_a && code_b, "both have a code");
  if (!code_a || !code_b) return;
  check(read_code(write_code(*code_a)) == code_a, "a real code comes back as it was");
  std::atomic<int> words{0};
  b.on_word = [&](Word word) { if (word == Word::ready) words++; };
  a.connect(*code_b);
  std::this_thread::sleep_for(std::chrono::seconds(2));  // Nobody presses Enter at the same time.
  b.connect(*code_a);
  check(a.wait_until_open(std::chrono::seconds(20)) && b.wait_until_open(std::chrono::seconds(20)), "they connect");
  check(a.digits().size() == 24 && a.digits() == b.digits(), "both see the same digits");
  check(a.digits() == same_digits(code_a->fingerprint, code_b->fingerprint), "the digits are those of the two certificates");
  auto between = code_b->fingerprint;  // Of somebody in the middle.
  between[0] ^= 1;
  check(a.digits() != same_digits(code_a->fingerprint, between), "another certificate has other digits");
  a.say(Word::ready);
  for (int i = 0; i < 100 && !words; i++) std::this_thread::sleep_for(std::chrono::milliseconds(20));
  check(words == 1, "a word arrives");
}

void wrong_person() {
  Link a("", 0), b("", 0);
  auto code_a = a.own_code(), code_b = b.own_code();
  if (!code_a || !code_b) return check(false, "both have a code");
  code_b->fingerprint[31] ^= 1;  // Someone else's certificate.
  a.connect(*code_b);
  b.connect(*code_a);
  check(!a.wait_until_open(std::chrono::seconds(5)), "another certificate is refused");
}

}  // namespace

int main() {
  codes();
  measuring();
  playing();
  level();
  connecting();
  wrong_person();
  if (!failed) std::cout << "all good" << std::endl;
  return failed != 0;
}
