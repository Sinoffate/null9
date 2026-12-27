// What the trial and its test must agree on.
#pragma once

constexpr wchar_t kOverlayClass[] = L"Null9OverlayTrial";

enum OverlayHotkey {
  kHotkeyShow = 1,     // Ctrl+Alt+F8
  kHotkeyMove = 2,     // Ctrl+Alt+F9
  kHotkeyCapture = 3,  // Ctrl+Alt+F10
  kHotkeyQuit = 4,     // Ctrl+Alt+F11
  kHotkeyLeft = 5,     // The arrow keys, only while the overlay is being moved
  kHotkeyUp = 6,
  kHotkeyRight = 7,
  kHotkeyDown = 8,
};
