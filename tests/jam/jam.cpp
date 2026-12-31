// The parts of the trial that have to keep exact time. Nothing here is meant for the app.
//
//   jam measure <in.raw> <out.raw> <play to> <listen to>   plays a sound and records what comes back
//   jam relay <listen ip:port> <to ip:port> <ms> <jitter ms> <loss> <seed>   a network of a chosen kind
//   jam send <from> <frame samples> <kbit/s>                 one player: sound, Opus, sealing, network
//   jam hear <to> <frame samples> <wait samples>             the other player
//
// `send` and `hear` swap their connection details as lines on standard input and output.

#include <arpa/inet.h>
#include <jack/jack.h>
#include <openssl/evp.h>
#include <opus/opus.h>
#include <poll.h>
#include <semaphore.h>
#include <unistd.h>

#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstring>
#include <fstream>
#include <iostream>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <queue>
#include <random>
#include <rtc/rtc.hpp>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

using std::string;
constexpr int RATE = 48000;

[[noreturn]] void fail(const string &why) {
  std::cerr << "jam: " << why << std::endl;
  std::_Exit(1);
}

// ---------------------------------------------------------------- sound system

struct Ports {
  jack_client_t *client = nullptr;
  std::array<jack_port_t *, 2> in{}, out{};
  std::atomic<int> skipped{0};  // Blocks that the sound system left out because the machine was too slow.
  // How many samples the clock has gained on the count since the last cycle. Below zero after a
  // block too many was taken as left out.
  int64_t shift = 0;
  jack_time_t first = 0;
  int64_t cycles = 0, seen = 0;
  double usual = 0;
  int off_time = 0;  // Cycles in a row that began at another time than their number says.

  Ports(const char *name, bool hears, bool plays) {
    client = jack_client_open(name, JackNoStartServer, nullptr);
    if (!client) fail("no sound system");
    if (jack_get_sample_rate(client) != RATE) fail("the sound system must run at 48000 Hz");
    for (int i = 0; i < 2; i++) {
      const string side = i ? "R" : "L";
      if (hears) in[i] = jack_port_register(client, ("in" + side).c_str(), JACK_DEFAULT_AUDIO_TYPE, JackPortIsInput, 0);
      if (plays) out[i] = jack_port_register(client, ("out" + side).c_str(), JACK_DEFAULT_AUDIO_TYPE, JackPortIsOutput, 0);
    }
  }
  // To be called in each cycle. Returns the time at which it began.
  jack_time_t began(jack_nframes_t n) {
    jack_nframes_t frames;
    jack_time_t begin = 0, next;
    float length;
    if (jack_get_cycle_times(client, &frames, &begin, &next, &length)) fail("no time");
    if (!first) first = begin;
    const double ahead = static_cast<double>(begin - first) * RATE / 1e6 / n - static_cast<double>(cycles++);
    if (seen++ < 200) usual = std::min(usual, ahead);  // The first block of all may have been a late one.
    // One late block proves nothing, because the next can come early. So this waits a while.
    off_time = std::abs(ahead - usual) > 0.6 ? off_time + 1 : 0;
    shift = 0;
    if (off_time > 40) {
      const int64_t blocks = std::llround(ahead - usual);
      skipped += static_cast<int>(blocks);
      cycles += blocks;
      shift = blocks * n;
      off_time = 0;
    }
    return begin;
  }
  float *input(int side, jack_nframes_t n) { return static_cast<float *>(jack_port_get_buffer(in[side], n)); }
  float *output(int side, jack_nframes_t n) { return static_cast<float *>(jack_port_get_buffer(out[side], n)); }

  void link(const string &device, bool from_device) {
    // The device's ports in the order that the sound system lists them: left, then right.
    const char **found = jack_get_ports(client, ("^" + device + "[^:]*:").c_str(), JACK_DEFAULT_AUDIO_TYPE,
                                        from_device ? JackPortIsOutput : JackPortIsInput);
    for (int i = 0; i < 2; i++) {
      if (!found || !found[i]) fail("no such device: " + device);
      const char *mine = jack_port_name(from_device ? in[i] : out[i]);
      const int bad = from_device ? jack_connect(client, found[i], mine) : jack_connect(client, mine, found[i]);
      if (bad) fail("cannot connect to " + device);
    }
    jack_free(found);
  }
};

struct Measure : Ports {
  std::vector<float> sound, heard;
  size_t at = 0;
  std::atomic<bool> done{false};
  Measure() : Ports("jam-measure", true, true) {}
  static int cycle(jack_nframes_t n, void *arg) {
    auto &me = *static_cast<Measure *>(arg);
    me.began(n);
    for (int side = 0; side < 2; side++) {
      const float *in = me.input(side, n);
      float *out = me.output(side, n);
      for (jack_nframes_t i = 0; i < n; i++) {
        const size_t k = (me.at + i) * 2 + side;
        out[i] = k < me.sound.size() ? me.sound[k] : 0;
        if (k < me.heard.size()) me.heard[k] = in[i];
      }
    }
    me.at += n;
    if (me.at * 2 >= me.heard.size()) me.done = true;
    return 0;
  }
};

int measure(char **arg) {
  Measure m;
  std::ifstream file(arg[0], std::ios::binary | std::ios::ate);
  if (!file) fail("cannot read the sound");
  m.sound.resize(static_cast<size_t>(file.tellg()) / sizeof(float));
  file.seekg(0);
  file.read(reinterpret_cast<char *>(m.sound.data()), static_cast<std::streamsize>(m.sound.size() * sizeof(float)));
  m.heard.resize(m.sound.size());
  jack_set_process_callback(m.client, Measure::cycle, &m);
  jack_activate(m.client);
  m.link(arg[2], false);
  m.link(arg[3], true);
  while (!m.done) usleep(20000);
  const int block = static_cast<int>(jack_get_buffer_size(m.client));
  jack_client_close(m.client);
  std::ofstream(arg[1], std::ios::binary)
      .write(reinterpret_cast<char *>(m.heard.data()), static_cast<std::streamsize>(m.heard.size() * sizeof(float)));
  std::cout << "{\"block\": " << block << ", \"skipped\": " << m.skipped << "}" << std::endl;
  return 0;
}

// ---------------------------------------------------------------- network

using Clock = std::chrono::steady_clock;

sockaddr_in address(const string &text) {
  const auto colon = text.rfind(':');
  sockaddr_in a{};
  a.sin_family = AF_INET;
  if (colon == string::npos || inet_pton(AF_INET, text.substr(0, colon).c_str(), &a.sin_addr) != 1) fail("bad address " + text);
  a.sin_port = htons(static_cast<uint16_t>(std::stoi(text.substr(colon + 1))));
  return a;
}

struct Packet {
  Clock::time_point due;
  uint64_t number;
  int from;
  sockaddr_in to;
  std::vector<char> data;
  bool operator<(const Packet &other) const { return std::tie(other.due, other.number) < std::tie(due, number); }
};

// Every client gets its own socket towards the far side, as behind a home router.
int relay(char **arg) {
  const sockaddr_in here = address(arg[0]), there = address(arg[1]);
  const double delay = std::stod(arg[2]), jitter = std::stod(arg[3]), loss = std::stod(arg[4]);
  std::mt19937_64 random(std::stoull(arg[5]));
  std::uniform_real_distribution<double> one(0, 1);

  auto open = [](const sockaddr_in *bind_to) {
    const int s = socket(AF_INET, SOCK_DGRAM | SOCK_NONBLOCK, 0);
    if (s < 0 || (bind_to && bind(s, reinterpret_cast<const sockaddr *>(bind_to), sizeof *bind_to))) fail("cannot listen");
    return s;
  };
  std::vector<pollfd> sockets{{open(&here), POLLIN, 0}, {STDIN_FILENO, POLLIN, 0}};
  struct Client { sockaddr_in at; Clock::time_point last_up{}, last_down{}; };
  std::map<uint64_t, int> known;  // The client's address, and the place of its socket.
  std::map<int, Client> clients;
  std::priority_queue<Packet> waiting;
  uint64_t number = 0, dropped = 0, bytes = 0;
  std::array<char, 2048> buffer;

  auto hold = [&](int from, const sockaddr_in &to, Clock::time_point &last, ssize_t size) {
    number++;
    bytes += static_cast<uint64_t>(size) + 28;  // With the headers of IP and UDP.
    if (one(random) < loss) { dropped++; return; }
    const double ms = delay + jitter * one(random);
    // A queue never lets a later packet overtake an earlier one.
    last = std::max(last, Clock::now() + std::chrono::nanoseconds(static_cast<int64_t>(ms * 1e6)));
    waiting.push({last, number, from, to, {buffer.data(), buffer.data() + size}});
  };

  std::cout << "ready" << std::endl;
  for (;;) {
    timespec timeout{3600, 0};
    if (!waiting.empty()) {
      const auto left = std::max<int64_t>(0, std::chrono::nanoseconds(waiting.top().due - Clock::now()).count());
      timeout = {left / 1000000000, left % 1000000000};
    }
    ppoll(sockets.data(), sockets.size(), &timeout, nullptr);
    while (!waiting.empty() && waiting.top().due <= Clock::now()) {
      const Packet &p = waiting.top();
      sendto(p.from, p.data.data(), p.data.size(), 0, reinterpret_cast<const sockaddr *>(&p.to), sizeof p.to);
      waiting.pop();
    }
    if (sockets[1].revents) {  // A line or the end of the input stops it.
      std::cout << "{\"packets\": " << number << ", \"dropped\": " << dropped << ", \"bytes\": " << bytes << "}" << std::endl;
      return 0;
    }
    const size_t count = sockets.size();
    for (size_t i = 0; i < count; i++) {
      if (i == 1 || !sockets[i].revents) continue;
      sockaddr_in from{};
      socklen_t length = sizeof from;
      ssize_t size;
      while ((size = recvfrom(sockets[i].fd, buffer.data(), buffer.size(), 0, reinterpret_cast<sockaddr *>(&from), &length)) >= 0) {
        if (i == 0) {
          const uint64_t id = (uint64_t{from.sin_addr.s_addr} << 16) | from.sin_port;
          if (!known.contains(id)) {
            sockets.push_back({open(nullptr), POLLIN, 0});
            known[id] = static_cast<int>(sockets.size()) - 1;
            clients[known[id]] = {from};
          }
          hold(sockets[static_cast<size_t>(known[id])].fd, there, clients[known[id]].last_up, size);
        } else {
          Client &client = clients[static_cast<int>(i)];
          hold(sockets[0].fd, client.at, client.last_down, size);
        }
      }
    }
  }
}

// ---------------------------------------------------------------- sealing

// Stands in for the sealing with the media keys of a call. The key is made for one run, and
// the number of a packet is never used twice. AES-GCM comes from OpenSSL.
struct Seal {
  static constexpr int TAG = 16;
  std::array<unsigned char, 16> key{};
  EVP_CIPHER_CTX *context = EVP_CIPHER_CTX_new();
  Seal() {
    const char *hex = std::getenv("JAM_KEY");
    if (!hex || std::strlen(hex) != 32) fail("JAM_KEY must hold 32 hex digits");
    for (size_t i = 0; i < 16; i++) key[i] = static_cast<unsigned char>(std::stoi(string(hex + 2 * i, 2), nullptr, 16));
  }
  // Works on `size` bytes behind the packet's number, which is signed too.
  bool run(bool sealing, uint32_t number, unsigned char *data, int size, unsigned char *tag) {
    std::array<unsigned char, 12> nonce{};
    std::memcpy(nonce.data(), &number, 4);
    int done = 0;
    return EVP_CipherInit_ex(context, EVP_aes_128_gcm(), nullptr, key.data(), nonce.data(), sealing) == 1 &&
           EVP_CipherUpdate(context, nullptr, &done, nonce.data(), 4) == 1 &&
           EVP_CipherUpdate(context, data, &done, data, size) == 1 &&
           (sealing || EVP_CIPHER_CTX_ctrl(context, EVP_CTRL_GCM_SET_TAG, TAG, tag) == 1) &&
           EVP_CipherFinal_ex(context, data + done, &done) == 1 &&
           (!sealing || EVP_CIPHER_CTX_ctrl(context, EVP_CTRL_GCM_GET_TAG, TAG, tag) == 1);
  }
};

// ---------------------------------------------------------------- the connection

string one_line(string text) {
  string out;
  for (char c : text) if (c == '\n') out += '|'; else if (c != '\r') out += c;
  return out;
}

struct Connection {
  std::shared_ptr<rtc::PeerConnection> peer;
  std::shared_ptr<rtc::DataChannel> channel;
  std::atomic<bool> open{false};

  explicit Connection(bool calls, std::function<void(rtc::binary)> got) {
    rtc::Configuration settings;
    peer = std::make_shared<rtc::PeerConnection>(settings);
    peer->onGatheringStateChange([this](rtc::PeerConnection::GatheringState state) {
      if (state == rtc::PeerConnection::GatheringState::Complete)
        std::cout << one_line(string(*peer->localDescription())) << std::endl;
    });
    auto use = [this, got](std::shared_ptr<rtc::DataChannel> c) {
      channel = c;
      c->onOpen([this] { open = true; });
      c->onMessage([got](rtc::message_variant m) { if (auto *b = std::get_if<rtc::binary>(&m)) got(std::move(*b)); });
    };
    if (calls) {
      // Sound that comes too late is worth nothing, so nothing is sent again or put in order.
      rtc::DataChannelInit init;
      init.reliability.unordered = true;
      init.reliability.maxRetransmits = 0;
      use(peer->createDataChannel("sound", init));
    } else {
      peer->onDataChannel(use);
    }
  }
  void take(const char *kind) {
    string line;
    if (!std::getline(std::cin, line)) fail("no connection details");
    for (char &c : line) if (c == '|') c = '\n';
    peer->setRemoteDescription(rtc::Description(line, kind));
  }
  void wait() {
    for (int i = 0; !open; i++) {
      if (i > 1000) fail("no connection within 10 seconds");
      usleep(10000);
    }
  }
};

constexpr int NUMBER = 4;
constexpr int LARGEST = 1275;

struct Sender : Ports {
  std::vector<float> ring = std::vector<float>(RATE * 2);
  std::atomic<uint64_t> written{0};
  sem_t more;
  Sender() : Ports("jam-send", true, false) { sem_init(&more, 0, 0); }
  static int cycle(jack_nframes_t n, void *arg) {
    auto &me = *static_cast<Sender *>(arg);
    me.began(n);
    // Silence stands in for what was left out. Otherwise everything after it would come later.
    if (me.shift < 0) return 0;
    uint64_t at = me.written;
    for (int64_t i = 0; i < me.shift; i++, at++) me.ring[(at % RATE) * 2] = me.ring[(at % RATE) * 2 + 1] = 0;
    for (int side = 0; side < 2; side++) {
      const float *in = me.input(side, n);
      for (jack_nframes_t i = 0; i < n; i++) me.ring[((at + i) % RATE) * 2 + static_cast<size_t>(side)] = in[i];
    }
    me.written = at + n;
    sem_post(&me.more);
    return 0;
  }
};

int send(char **arg) {
  const int frame = std::stoi(arg[1]), kbits = std::stoi(arg[2]);
  int error = 0;
  OpusEncoder *encoder = opus_encoder_create(RATE, 2, OPUS_APPLICATION_RESTRICTED_LOWDELAY, &error);
  if (error) fail(opus_strerror(error));
  opus_encoder_ctl(encoder, OPUS_SET_BITRATE(kbits * 1000));
  opus_encoder_ctl(encoder, OPUS_SET_VBR(0));  // Every packet has the same size.
  Seal seal;
  Sender me;
  Connection connection(true, [](rtc::binary) {});
  connection.take("answer");
  connection.wait();
  jack_set_process_callback(me.client, Sender::cycle, &me);
  jack_activate(me.client);
  me.link(arg[0], true);
  std::cout << "open" << std::endl;

  std::atomic<bool> stop{false};
  std::thread waits([&] { string line; std::getline(std::cin, line); stop = true; sem_post(&me.more); });
  std::vector<float> sound(static_cast<size_t>(frame) * 2);
  uint64_t taken = 0;
  uint32_t number = 0;
  int smallest = LARGEST, largest = 0;
  while (!stop) {
    sem_wait(&me.more);
    while (me.written - taken >= static_cast<uint64_t>(frame)) {
      for (size_t i = 0; i < sound.size(); i++) sound[i] = me.ring[((taken + i / 2) % RATE) * 2 + i % 2];
      taken += static_cast<uint64_t>(frame);
      std::array<unsigned char, NUMBER + LARGEST + Seal::TAG> packet;
      std::memcpy(packet.data(), &number, NUMBER);
      const int size = opus_encode_float(encoder, sound.data(), frame, packet.data() + NUMBER, LARGEST);
      if (size < 0) fail(opus_strerror(size));
      if (!seal.run(true, number, packet.data() + NUMBER, size, packet.data() + NUMBER + size)) fail("cannot seal");
      smallest = std::min(smallest, size);
      largest = std::max(largest, size);
      number++;
      connection.channel->send(reinterpret_cast<const rtc::byte *>(packet.data()), static_cast<size_t>(NUMBER + size + Seal::TAG));
    }
  }
  waits.join();
  std::cout << "{\"packets\": " << number << ", \"smallest\": " << smallest << ", \"largest\": " << largest
            << ", \"skipped\": " << me.skipped << "}" << std::endl;
  std::_Exit(0);
}

struct Hearer : Ports {
  struct Slot { std::atomic<int64_t> number{-1}; int size = 0; std::array<unsigned char, LARGEST> data; };
  static constexpr size_t SLOTS = 512;
  static constexpr int WARM_UP = RATE;  // One second to learn how fast the network is.
  std::vector<Slot> slots = std::vector<Slot>(SLOTS);
  OpusDecoder *decoder = nullptr;
  Seal seal;
  int frame = 0, wait = 0;
  std::atomic<int64_t> fastest{INT64_MAX}, first_arrival{0};
  std::atomic<bool> warm{false};
  // Only the sound thread uses these.
  std::vector<float> pcm;
  int64_t at = 0, decoded = -1;
  bool started = false, in_gap = false;
  std::atomic<int64_t> played{0}, missing{0}, off{0}, gaps{0}, bad{0}, arrived{0};

  Hearer() : Ports("jam-hear", false, true) {}

  static int64_t samples(jack_time_t us) { return static_cast<int64_t>(us) * RATE / 1000000; }
  // The machine's own clock. `jack_frame_time` guesses between blocks, and was once 7 ms off.
  static int64_t now() { return samples(jack_get_time()); }

  void got(rtc::binary message) {
    const int size = static_cast<int>(message.size()) - NUMBER - Seal::TAG;
    if (size <= 0 || size > LARGEST) { bad++; return; }
    auto *bytes = reinterpret_cast<unsigned char *>(message.data());
    uint32_t number;
    std::memcpy(&number, bytes, NUMBER);
    if (!seal.run(false, number, bytes + NUMBER, size, bytes + NUMBER + size)) { bad++; return; }
    Slot &slot = slots[number % SLOTS];
    slot.number = -1;
    slot.size = size;
    std::memcpy(slot.data.data(), bytes + NUMBER, static_cast<size_t>(size));
    slot.number = number;
    if (!arrived++) first_arrival = now();
    if (!warm) {
      const int64_t offset = now() - int64_t{number} * frame;
      if (offset < fastest) fastest = offset;
      if (now() - first_arrival > WARM_UP) warm = true;
    }
  }

  void decode(int64_t number) {
    Slot &slot = slots[static_cast<size_t>(number) % SLOTS];
    const bool here = slot.number == number;
    played++;
    if (!here) {
      missing++;
      if (!in_gap) gaps++;
    }
    in_gap = !here;
    // Without a packet, Opus fills in from what came before.
    if (opus_decode_float(decoder, here ? slot.data.data() : nullptr, here ? slot.size : 0, pcm.data(), frame, 0) != frame) bad++;
    decoded = number;
  }

  static int cycle(jack_nframes_t n, void *arg) {
    auto &me = *static_cast<Hearer *>(arg);
    const jack_time_t begin = me.began(n);
    float *out[2] = {me.output(0, n), me.output(1, n)};
    if (!me.warm) {
      std::fill_n(out[0], n, 0.f);
      std::fill_n(out[1], n, 0.f);
      return 0;
    }
    // The last sample of this block has to be here now, so the block itself is always waited for.
    const int64_t wanted = samples(begin) - me.fastest - static_cast<int64_t>(n) - me.wait;
    me.off = me.at - wanted;
    if (!me.started) {
      me.off = 0;
      me.at = wanted;
      me.decoded = me.at / me.frame - 1;
      me.started = true;
    }
    // Back to the place that the clock says, as an app has to do after a hiccup.
    if (me.shift) me.at = wanted;
    for (jack_nframes_t i = 0; i < n; i++, me.at++) {
      const int64_t number = me.at / me.frame;
      if (number != me.decoded) me.decode(number);
      const auto k = static_cast<size_t>(me.at % me.frame) * 2;
      out[0][i] = me.pcm[k];
      out[1][i] = me.pcm[k + 1];
    }
    return 0;
  }
};

int hear(char **arg) {
  Hearer me;
  me.frame = std::stoi(arg[1]);
  me.wait = std::stoi(arg[2]);
  me.pcm.resize(static_cast<size_t>(me.frame) * 2);
  int error = 0;
  me.decoder = opus_decoder_create(RATE, 2, &error);
  if (error) fail(opus_strerror(error));
  Connection connection(false, [&me](rtc::binary m) { me.got(std::move(m)); });
  jack_set_process_callback(me.client, Hearer::cycle, &me);
  jack_activate(me.client);
  me.link(arg[0], false);
  connection.take("offer");
  connection.wait();
  std::cout << "open" << std::endl;
  string line;
  // Each line asks for the counts so far.
  while (std::getline(std::cin, line)) {
    std::cout << "{\"played\": " << me.played << ", \"missing\": " << me.missing << ", \"gaps\": " << me.gaps
              << ", \"refused\": " << me.bad << ", \"arrived\": " << me.arrived << ", \"off\": " << me.off << ", \"skipped\": " << me.skipped
              << "}" << std::endl;
  }
  std::_Exit(0);
}

int main(int count, char **arg) {
  const string what = count > 1 ? arg[1] : "";
  if (what == "measure" && count == 6) return measure(arg + 2);
  if (what == "relay" && count == 8) return relay(arg + 2);
  if (what == "send" && count == 5) return send(arg + 2);
  if (what == "hear" && count == 5) return hear(arg + 2);
  fail("see the top of jam.cpp for how to use it");
}
