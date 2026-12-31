// The direct connection between the two programs. DTLS seals everything, and each side only accepts the
// certificate whose fingerprint is in the other's code. The library does all of the cryptography.
#pragma once

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <rtc/rtc.hpp>
#include <string>

#include "code.hpp"

// All that the programs ever say to each other besides sound: one byte.
enum class Word : uint8_t { ready = 1, begin = 2, done = 3, bye = 4 };

class Link {
 public:
  std::function<void(const uint8_t *data, size_t size)> on_sound;  // Set these before `connect`.
  std::function<void(Word)> on_word;
  std::function<void()> on_end;

  static constexpr size_t LARGEST = 1200;

  Link(const std::string &server, uint16_t port) {
    rtc::Configuration settings;
    if (!server.empty()) settings.iceServers.emplace_back(server, port);
    settings.maxMessageSize = LARGEST;
    settings.disableAutoNegotiation = true;
    peer_ = std::make_shared<rtc::PeerConnection>(settings);
    peer_->onGatheringStateChange([this](rtc::PeerConnection::GatheringState state) {
      if (state == rtc::PeerConnection::GatheringState::Complete) tell([this] { gathered_ = true; });
    });
    peer_->onStateChange([this](rtc::PeerConnection::State state) {
      using State = rtc::PeerConnection::State;
      if (state == State::Failed || state == State::Closed || state == State::Disconnected) end();
    });
    // Both sides open the same two channels, so neither can open another one.
    rtc::DataChannelInit init;
    init.negotiated = true;
    init.id = 1;
    init.reliability.unordered = true;  // Sound that comes too late is worth nothing, so nothing is sent again.
    init.reliability.maxRetransmits = 0;
    sound_ = peer_->createDataChannel("sound", init);
    init.id = 2;
    init.reliability = {};
    words_ = peer_->createDataChannel("words", init);
    for (auto &channel : {sound_, words_}) {
      channel->onOpen([this] { tell([this] { open_++; }); });
      channel->onClosed([this] { end(); });
    }
    sound_->onMessage([this](rtc::binary data) { if (on_sound) on_sound(reinterpret_cast<const uint8_t *>(data.data()), data.size()); },
                      [](rtc::string) {});
    words_->onMessage([this](rtc::binary data) {
      if (data.size() == 1 && data[0] >= rtc::byte{1} && data[0] <= rtc::byte{4} && on_word) on_word(static_cast<Word>(data[0]));
    }, [](rtc::string) {});
  }
  ~Link() { stop(); }
  // After this, it calls nothing any more.
  void stop() {
    peer_->resetCallbacks();
    for (auto &channel : {sound_, words_}) channel->resetCallbacks();
    peer_->close();
  }
  Link(const Link &) = delete;
  Link &operator=(const Link &) = delete;

  // Our own code, once the machine and the server have said where we are.
  std::optional<Code> own_code() {
    peer_->setLocalDescription(rtc::Description::Type::Offer);
    std::unique_lock lock(mutex_);
    changed_.wait_for(lock, std::chrono::seconds(15), [this] { return gathered_; });
    lock.unlock();
    const auto mine = peer_->localDescription();
    if (!mine || !mine->fingerprint() || !mine->iceUfrag() || !mine->icePwd()) return {};
    Code code;
    code.name = *mine->iceUfrag();
    code.password = *mine->icePwd();
    const auto fingerprint = read_fingerprint(*mine->fingerprint());
    if (!fingerprint) return {};
    code.fingerprint = *fingerprint;
    // What the server saw comes first, because the code has room for only a few.
    for (const bool seen_by_server : {true, false}) {
      for (rtc::Candidate candidate : mine->candidates()) {
        if ((candidate.type() != rtc::Candidate::Type::Host) != seen_by_server) continue;
        if (!candidate.resolve(rtc::Candidate::ResolveMode::Simple)) continue;
        const auto address = read_address(candidate, seen_by_server);
        if (address && code.addresses.size() < Code::MOST) code.addresses.push_back(*address);
      }
    }
    if (code.addresses.empty()) return {};
    mine_ = code;
    return code;
  }

  // Starts to look for the other side. Both sides have to do this within half a minute.
  void connect(const Code &other) {
    // One of the two has to begin the handshake. Both see the same two fingerprints, so both agree who.
    const bool they_begin = other.fingerprint > mine_.fingerprint;
    std::string text = "v=0\r\no=- 0 0 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\na=group:BUNDLE 0\r\n"
                       "m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\nc=IN IP4 0.0.0.0\r\na=mid:0\r\na=sendrecv\r\n"
                       "a=sctp-port:5000\r\na=max-message-size:" + std::to_string(LARGEST) + "\r\n";
    text += std::string("a=setup:") + (they_begin ? "active" : "passive") + "\r\n";
    text += "a=ice-ufrag:" + other.name + "\r\na=ice-pwd:" + other.password + "\r\na=fingerprint:sha-256 ";
    for (size_t i = 0; i < 32; i++) {
      const char *digits = "0123456789ABCDEF";
      if (i) text += ':';
      text += digits[other.fingerprint[i] >> 4];
      text += digits[other.fingerprint[i] & 15];
    }
    text += "\r\n";
    int number = 0;
    for (const Address &a : other.addresses) {
      const uint32_t priority = (a.public_ ? 100u : 126u) << 24 | static_cast<uint32_t>(65535 - number) << 8 | 255u;
      text += "a=candidate:" + std::to_string(++number) + " 1 UDP " + std::to_string(priority) + " " + numbers(a) + " " +
              std::to_string(a.port) + (a.public_ ? std::string(" typ srflx raddr 0.0.0.0 rport 0") : std::string(" typ host")) + "\r\n";
    }
    text += "a=end-of-candidates\r\n";
    peer_->setRemoteDescription(rtc::Description(text, rtc::Description::Type::Answer));
  }

  bool wait_until_open(std::chrono::seconds longest) {
    std::unique_lock lock(mutex_);
    changed_.wait_for(lock, longest, [this] { return open_ == 2 || ended_; });
    return open_ == 2 && !ended_;
  }

  // What both people compare. From the certificate that the other side has shown, not from its code. Empty if it fails.
  std::string digits() {
    const auto theirs = read_fingerprint(peer_->remoteFingerprint());
    return theirs ? same_digits(mine_.fingerprint, *theirs) : "";
  }

  bool send_sound(const uint8_t *data, size_t size) { return send(*sound_, data, size); }
  bool say(Word word) {
    const auto byte = static_cast<uint8_t>(word);
    return send(*words_, &byte, 1);
  }
  // Whether the two are in one home, as far as the addresses tell.
  bool nearby() {
    rtc::Candidate ours, theirs;
    if (!peer_->getSelectedCandidatePair(&ours, &theirs)) return false;
    const std::string text = theirs.address().value_or("");
    return text.starts_with("10.") || text.starts_with("192.168.") || text.starts_with("fe80") || text.starts_with("fd") ||
           (text.starts_with("172.") && text.size() > 6 && text[6] == '.' && text.substr(4, 2) >= "16" && text.substr(4, 2) <= "31");
  }

 private:
  std::shared_ptr<rtc::PeerConnection> peer_;
  std::shared_ptr<rtc::DataChannel> sound_, words_;
  std::mutex mutex_;
  std::condition_variable changed_;
  bool gathered_ = false, ended_ = false;
  int open_ = 0;
  Code mine_;

  template <typename Change>
  void tell(Change change) {
    { std::lock_guard lock(mutex_); change(); }
    changed_.notify_all();
  }
  void end() {
    bool before = false;
    tell([&] { before = ended_; ended_ = true; });
    if (!before && on_end) on_end();
  }
  static bool send(rtc::DataChannel &channel, const uint8_t *data, size_t size) {
    try {
      return channel.isOpen() && channel.send(reinterpret_cast<const rtc::byte *>(data), size);
    } catch (const std::exception &) {
      return false;  // It closed in the meantime.
    }
  }

  static std::optional<std::array<uint8_t, 32>> read_fingerprint(const rtc::CertificateFingerprint &from) {
    const std::string &hex = from.value;  // "AB:CD:..."
    if (from.algorithm != rtc::CertificateFingerprint::Algorithm::Sha256 || hex.size() != 95) return {};
    std::array<uint8_t, 32> out;
    for (size_t i = 0; i < 32; i++) out[i] = static_cast<uint8_t>(std::stoi(hex.substr(i * 3, 2), nullptr, 16));
    return out;
  }

  static std::string numbers(const Address &a) {
    std::string text;
    if (!a.six) {
      for (size_t i = 0; i < 4; i++) text += (i ? "." : "") + std::to_string(a.bytes[i]);
      return text;
    }
    const char *digits = "0123456789abcdef";
    for (size_t i = 0; i < 16; i++) {
      if (i && i % 2 == 0) text += ':';
      text += digits[a.bytes[i] >> 4];
      text += digits[a.bytes[i] & 15];
    }
    return text;
  }
  static std::optional<Address> read_address(const rtc::Candidate &candidate, bool seen_by_server);
};
