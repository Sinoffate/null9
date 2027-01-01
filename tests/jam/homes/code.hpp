// The code that two people give each other. It holds what one program needs to find the other and to
// know that it is the right one. Whatever comes in is checked here, field by field, and nothing of it
// is ever used as text.
#pragma once

#include <openssl/evp.h>

#include <algorithm>
#include <array>
#include <cstdint>
#include <cstring>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

struct Address {
  bool six = false;     // IPv6
  bool public_ = false;  // What a server saw, not what the machine calls itself.
  std::array<uint8_t, 16> bytes{};
  uint16_t port = 0;
  size_t size() const { return six ? 16 : 4; }
  bool operator==(const Address &) const = default;
};

struct Code {
  static constexpr size_t MOST = 6;        // Addresses.
  static constexpr size_t LONGEST = 512;  // Characters.
  static constexpr uint8_t VERSION = 1;
  std::array<uint8_t, 32> fingerprint{};  // Of the certificate, SHA-256.
  std::string name, password;             // Of this one try, called ufrag and pwd in ICE.
  std::vector<Address> addresses;
  bool operator==(const Code &) const = default;
};

namespace code_detail {
constexpr std::string_view DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
constexpr std::string_view START = "jam1.";
constexpr size_t CHECK = 4;  // Bytes that find a typing mistake. They don't protect against anyone.

inline std::array<uint8_t, 32> sha256(const uint8_t *data, size_t size) {
  std::array<uint8_t, 32> out{};
  unsigned int length = 0;
  if (EVP_Digest(data, size, out.data(), &length, EVP_sha256(), nullptr) != 1 || length != 32) std::abort();
  return out;
}

// The characters that ICE allows (RFC 8839). None of them can end a line.
inline bool plain(std::string_view text, size_t least) {
  return text.size() >= least && text.size() <= 64 && std::all_of(text.begin(), text.end(), [](char c) {
           return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '+' || c == '/';
         });
}
}  // namespace code_detail

inline std::string write_code(const Code &code) {
  std::vector<uint8_t> out{Code::VERSION};
  out.insert(out.end(), code.fingerprint.begin(), code.fingerprint.end());
  for (const std::string *text : {&code.name, &code.password}) {
    out.push_back(static_cast<uint8_t>(text->size()));
    out.insert(out.end(), text->begin(), text->end());
  }
  const size_t count = std::min(code.addresses.size(), Code::MOST);
  out.push_back(static_cast<uint8_t>(count));
  for (size_t i = 0; i < count; i++) {
    const Address &a = code.addresses[i];
    out.push_back(static_cast<uint8_t>((a.six ? 1 : 0) | (a.public_ ? 2 : 0)));
    out.insert(out.end(), a.bytes.begin(), a.bytes.begin() + static_cast<std::ptrdiff_t>(a.size()));
    out.push_back(static_cast<uint8_t>(a.port >> 8));
    out.push_back(static_cast<uint8_t>(a.port & 255));
  }
  const auto check = code_detail::sha256(out.data(), out.size());
  out.insert(out.end(), check.begin(), check.begin() + code_detail::CHECK);

  std::string text(code_detail::START);
  uint32_t bits = 0;
  int held = 0;
  for (uint8_t byte : out) {
    bits = (bits << 8) | byte;
    for (held += 8; held >= 6; held -= 6) text += code_detail::DIGITS[(bits >> (held - 6)) & 63];
  }
  if (held) text += code_detail::DIGITS[(bits << (6 - held)) & 63];
  return text;
}

inline std::optional<Code> read_code(std::string_view typed) {
  if (typed.size() > 2 * Code::LONGEST) return {};
  std::string text;  // A chat may have broken the line.
  for (char c : typed)
    if (c != ' ' && c != '\t' && c != '\r' && c != '\n') text += c;
  if (text.size() > Code::LONGEST || !text.starts_with(code_detail::START)) return {};

  std::vector<uint8_t> in;
  uint32_t bits = 0;
  int held = 0;
  for (char c : std::string_view(text).substr(code_detail::START.size())) {
    const size_t digit = code_detail::DIGITS.find(c);
    if (digit == std::string_view::npos) return {};
    bits = (bits << 6) | static_cast<uint32_t>(digit);
    if ((held += 6) >= 8) in.push_back(static_cast<uint8_t>(bits >> (held -= 8)));
  }
  if (in.size() <= code_detail::CHECK) return {};
  const size_t end = in.size() - code_detail::CHECK;
  const auto check = code_detail::sha256(in.data(), end);
  if (!std::equal(check.begin(), check.begin() + code_detail::CHECK, in.begin() + static_cast<std::ptrdiff_t>(end))) return {};

  size_t at = 0;
  bool bad = false;
  auto take = [&](uint8_t *to, size_t size) {
    if (bad || end - at < size) { bad = true; return; }
    std::memcpy(to, in.data() + at, size);
    at += size;
  };
  auto one = [&] { uint8_t byte = 0; take(&byte, 1); return byte; };

  Code code;
  if (one() != Code::VERSION) return {};
  take(code.fingerprint.data(), code.fingerprint.size());
  for (std::string *part : {&code.name, &code.password}) {
    part->resize(one());
    if (!part->empty()) take(reinterpret_cast<uint8_t *>(part->data()), part->size());
  }
  // At least 4 and 22 characters, as RFC 8839 says.
  if (bad || !code_detail::plain(code.name, 4) || !code_detail::plain(code.password, 22)) return {};
  const size_t count = one();
  if (bad || count == 0 || count > Code::MOST) return {};
  for (size_t i = 0; i < count; i++) {
    const uint8_t kind = one();
    if (kind > 3) return {};
    Address a;
    a.six = kind & 1;
    a.public_ = kind & 2;
    take(a.bytes.data(), a.size());
    const uint8_t high = one(), low = one();
    a.port = static_cast<uint16_t>(high << 8 | low);
    // Only addresses of one machine: not "any", not this machine itself, and not a whole group.
    const auto &b = a.bytes;
    const bool zero = std::all_of(b.begin(), b.begin() + 15, [](uint8_t x) { return x == 0; });
    if (a.port < 1024 || (a.six ? zero || b[0] == 0xff : b[0] == 0 || b[0] == 127 || b[0] >= 224)) return {};
    code.addresses.push_back(a);
  }
  if (bad || at != end) return {};
  return code;
}

// Digits that both people see, made from the certificates that the two programs really use. If somebody
// in the middle has changed the codes, each side sees another certificate, and so other digits.
//
// That somebody may try many certificates until the digits of both sides are the same. For 20 digits it takes
// about 2^33 tries, and scrypt makes each of them cost half a second and 128 MB. Fewer digits would not be enough.
inline std::string same_digits(std::array<uint8_t, 32> one, std::array<uint8_t, 32> other) {
  if (other < one) std::swap(one, other);  // Both sides have to get the same.
  std::array<uint8_t, 64> both;
  std::copy(one.begin(), one.end(), both.begin());
  std::copy(other.begin(), other.end(), both.begin() + 32);
  constexpr std::string_view PURPOSE = "null9 jam try, compare 1";
  std::array<uint8_t, 20> out;
  if (EVP_PBE_scrypt(reinterpret_cast<const char *>(both.data()), both.size(), reinterpret_cast<const uint8_t *>(PURPOSE.data()),
                     PURPOSE.size(), 1 << 17, 8, 1, 256 << 20, out.data(), out.size()) != 1)
    return "";
  std::string text;
  for (size_t i = 0; i < out.size(); i += 4) {
    const uint32_t four = (uint32_t{out[i]} << 24 | uint32_t{out[i + 1]} << 16 | uint32_t{out[i + 2]} << 8 | out[i + 3]) % 10000;
    const std::string digits = std::to_string(four);
    text += (i ? " " : "") + std::string(4 - digits.size(), '0') + digits;
  }
  return text;
}
