// The command for scripts, such as `null9 mute`. It asks the Null9 that runs, and never
// starts one. docs/control-from-programs.md describes it.
#ifndef NULL9_CONTROL_COMMAND_H_
#define NULL9_CONTROL_COMMAND_H_

#include <string>
#include <vector>

// What the arguments of the program ask for.
struct ControlCommand {
  // Whether the person meant a command at all, and not to start the app.
  bool is_meant = false;
  std::string key_file;
  std::string word;
  std::string name;
  // What to tell the person. Empty unless something is wrong.
  std::string problem;
};

// Only the first argument decides whether this is a command. The link of an invite comes
// from a web page and is always the first one, so that no page can give a command.
ControlCommand ReadControlCommand(const std::vector<std::string>& arguments);

// Runs the command in |arguments|, if they are one. Otherwise false. |exit_code| is 0 for
// "done", 1 for "refused", and 2 if nobody could be asked.
bool RunControlCommand(const std::vector<std::string>& arguments,
                       int* exit_code);

#endif  // NULL9_CONTROL_COMMAND_H_
