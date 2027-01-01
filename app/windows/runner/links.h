#ifndef RUNNER_LINKS_H_
#define RUNNER_LINKS_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <optional>
#include <string>
#include <vector>

// Hands the links of invites, null9://…, to the copy of the app that runs
// already. The other half is lib/invites/invite_links.dart, which decides what
// a link may do.
class Links {
 public:
  // Gives the link in |arguments| to the copy that runs. Returns whether there
  // was a link, and a copy that took it.
  static bool OpenOther(const wchar_t* window_class,
                        const std::vector<std::string>& arguments);

  void Start(flutter::BinaryMessenger* messenger);
  void Stop() { channel_ = nullptr; }

  // Passes on the link in a message from another copy. Null for anything else.
  std::optional<LRESULT> OnMessage(UINT message, LPARAM lparam);

 private:
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_LINKS_H_
