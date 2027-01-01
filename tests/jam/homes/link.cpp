#include "link.hpp"

#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
#else
#include <arpa/inet.h>
#endif

std::optional<Address> Link::read_address(const rtc::Candidate &candidate, bool seen_by_server) {
  const auto text = candidate.address();
  const auto port = candidate.port();
  if (!text || !port) return {};
  Address a;
  a.public_ = seen_by_server;
  a.port = *port;
  a.six = text->find(':') != std::string::npos;
  if (inet_pton(a.six ? AF_INET6 : AF_INET, text->c_str(), a.bytes.data()) != 1) return {};
  // Addresses that only hold on one cable (fe80) need more than a number, so they are left out.
  if (a.six && a.bytes[0] == 0xfe && (a.bytes[1] & 0xc0) == 0x80) return {};
  return a;
}
