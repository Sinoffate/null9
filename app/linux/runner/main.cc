#include "../../native/control_command/control_command.h"
#include "my_application.h"

int main(int argc, char** argv) {
  int exit_code = 0;
  if (RunControlCommand({argv + 1, argv + argc}, &exit_code)) return exit_code;
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
