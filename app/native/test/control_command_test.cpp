// Tests how control_command.cc reads its arguments. Build and run it with:
// c++ -std=c++17 -Wall -Werror app/native/test/control_command_test.cpp
//   app/native/control_command/control_command.cc -o /tmp/t && /tmp/t
// app/test/control/null9_command_test.dart tests the rest.
#include "../control_command/control_command.h"

#include <cstdio>

static int failures = 0;

static void Expect(const char* what, bool is_right) {
  if (is_right) return;
  failures++;
  std::printf("%s: wrong\n", what);
}

static ControlCommand Read(const std::vector<std::string>& arguments) {
  return ReadControlCommand(arguments);
}

int main() {
  const ControlCommand mute = Read({"mute"});
  Expect("a command", mute.is_meant && mute.problem.empty() &&
                          mute.word == "mute" && mute.key_file.empty());
  const ControlCommand join =
      Read({"--key-file", "my key", "join", "Staff room"});
  Expect("a command with a key and a name",
         join.is_meant && join.problem.empty() && join.word == "join" &&
             join.key_file == "my key" && join.name == "Staff room");

  // These start the app. A page in a browser chooses what stands in the link.
  Expect("no arguments", !Read({}).is_meant);
  Expect("the link of an invite",
         !Read({"null9://voice.example.org/invite#aaaa"}).is_meant);
  Expect("a link with a command", !Read({"null9:mute"}).is_meant);
  Expect("a link before a command",
         !Read({"null9://voice.example.org", "mute"}).is_meant);
  Expect("something else", !Read({"--enable-software-rendering"}).is_meant);

  // These are meant as commands, and must not start the app either.
  const std::vector<std::vector<std::string>> wrong = {
      {"--key-file"},
      {"--key-file", "k"},
      {"--key-file", "", "mute"},
      {"--key-file", "k", "share"},
      {"mute", "now"},
      {"join"},
      {"join", ""},
      {"join", "Staff", "room"},
      {"join", "a\nnull9 1 k unmute"},
      {"join", std::string("a\0b", 3)},
      {"join", std::string(401, 'a')},
  };
  for (const auto& arguments : wrong) {
    const ControlCommand command = Read(arguments);
    Expect("a wrong command", command.is_meant && !command.problem.empty() &&
                                  command.word.empty());
  }
  if (failures == 0) std::printf("All right\n");
  return failures == 0 ? 0 : 1;
}
