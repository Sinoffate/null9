#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "../../native/control_command/control_command.h"
#include "flutter_window.h"
#include "links.h"
#include "tray.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Windows would also look for DLLs in the folder that a script or a link
  // starts the app in, and someone else may have put one there.
  ::SetDllDirectoryW(L"");

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // A command for the copy that runs, such as `null9 mute`.
  int exit_code = EXIT_SUCCESS;
  if (RunControlCommand(command_line_arguments, &exit_code)) return exit_code;

  // The copy that runs already takes the link of an invite.
  if (Links::OpenOther(kWindowClassName, command_line_arguments)) {
    return EXIT_SUCCESS;
  }

  // Someone who starts the app while it is hidden wants that window back, not
  // a second copy of the app.
  if (Tray::OpenOther(kWindowClassName)) return EXIT_SUCCESS;

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Null9", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // The app can also quit by itself, and then its window is still open. Closing
  // it here lets go of Flutter first. The destructor would do so while the
  // window still passes messages on to it, and crash.
  window.Destroy();

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
