// A trial of the game overlay: an ordinary window that stays on top and lets the mouse
// through. The people in it are made up. It never opens, reads or changes another program.

#include <windows.h>
#include <objidl.h>
#include <gdiplus.h>
#include <shellapi.h>

#include <cstdio>

#include "overlay_trial.h"

namespace {

constexpr int kWidth = 260;
constexpr int kRowHeight = 34;
constexpr int kPadding = 10;
constexpr int kMargin = 24;
constexpr int kStep = 16;
constexpr UINT_PTR kTimer = 1;
constexpr int kTicksUntilReport = 5;

#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x11
#endif

struct Person {
  const wchar_t* name;
  bool talking;
  bool muted;
};

Person g_people[] = {
    {L"You (microphone open)", false, false},
    {L"Aiko", true, false},
    {L"Bram", false, false},
    {L"Chidi (muted)", false, true},
};
constexpr int kPeople = static_cast<int>(sizeof(g_people) / sizeof(g_people[0]));

HWND g_window = nullptr;
bool g_moving = false;
bool g_hidden_from_capture = false;
int g_ticks = 0;
int g_report_in = 0;
QUERY_USER_NOTIFICATION_STATE g_screen_state = QUNS_ACCEPTS_NOTIFICATIONS;

void Say(const char* text) {
  std::printf("%s\n", text);
  std::fflush(stdout);
}

float Scale() { return GetDpiForWindow(g_window) / 96.0f; }

void DrawPanel(Gdiplus::Graphics& canvas, int width, int height) {
  using namespace Gdiplus;
  canvas.SetSmoothingMode(SmoothingModeAntiAlias);
  canvas.SetTextRenderingHint(TextRenderingHintAntiAlias);
  canvas.ScaleTransform(Scale(), Scale());
  const float w = width / Scale();
  const float h = height / Scale();

  SolidBrush panel(Color(205, 18, 20, 26));
  canvas.FillRectangle(&panel, 0.0f, 0.0f, w, h);
  if (g_moving) {
    Pen border(Color(255, 255, 196, 0), 3.0f);
    canvas.DrawRectangle(&border, 1.5f, 1.5f, w - 3.0f, h - 3.0f);
  }

  FontFamily family(L"Segoe UI");
  Font font(&family, 14.0f, FontStyleRegular, UnitPixel);
  for (int i = 0; i < kPeople; i++) {
    const Person& person = g_people[i];
    const float y = static_cast<float>(kPadding + i * kRowHeight);
    // The shape differs as well as the colour: a full dot talks, a ring is quiet, and a
    // crossed ring is muted.
    Pen ring(person.muted ? Color(255, 240, 96, 96) : Color(255, 150, 156, 170), 2.0f);
    if (person.talking) {
      SolidBrush dot(Color(255, 72, 220, 130));
      canvas.FillEllipse(&dot, 12.0f, y + 9.0f, 16.0f, 16.0f);
    } else {
      canvas.DrawEllipse(&ring, 13.0f, y + 10.0f, 14.0f, 14.0f);
      if (person.muted) canvas.DrawLine(&ring, 13.0f, y + 24.0f, 27.0f, y + 10.0f);
    }
    SolidBrush text(person.talking ? Color(255, 255, 255, 255) : Color(255, 190, 195, 205));
    canvas.DrawString(person.name, -1, &font, PointF(38.0f, y + 7.0f), &text);
  }
}

// Draws only when something changed, so a quiet call costs the game nothing here.
void Draw() {
  const int width = static_cast<int>(kWidth * Scale());
  const int height = static_cast<int>((kPeople * kRowHeight + 2 * kPadding) * Scale());

  HDC screen = GetDC(nullptr);
  HDC memory = CreateCompatibleDC(screen);
  BITMAPINFO info = {};
  info.bmiHeader.biSize = sizeof(info.bmiHeader);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  void* pixels = nullptr;
  HBITMAP bitmap = CreateDIBSection(screen, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
  HGDIOBJ previous = SelectObject(memory, bitmap);
  {
    Gdiplus::Bitmap target(width, height, width * 4, PixelFormat32bppPARGB,
                           static_cast<BYTE*>(pixels));
    Gdiplus::Graphics canvas(&target);
    DrawPanel(canvas, width, height);
  }
  SIZE size = {width, height};
  POINT origin = {0, 0};
  BLENDFUNCTION blend = {AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
  if (!UpdateLayeredWindow(g_window, screen, nullptr, &size, memory, &origin, 0, &blend,
                           ULW_ALPHA)) {
    std::printf("Windows refused to draw the overlay: error %lu\n", GetLastError());
    std::fflush(stdout);
  }
  SelectObject(memory, previous);
  DeleteObject(bitmap);
  DeleteDC(memory);
  ReleaseDC(nullptr, screen);
}

void StayOnTop() {
  SetWindowPos(g_window, HWND_TOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
}

// Windows calls this in our own process, so nothing is loaded into the game.
void CALLBACK FrontChanged(HWINEVENTHOOK, DWORD, HWND, LONG, LONG, DWORD, DWORD) {
  StayOnTop();
  g_report_in = kTicksUntilReport;
}

bool IsAboveUs(HWND other) {
  for (HWND window = GetWindow(g_window, GW_HWNDPREV); window;
       window = GetWindow(window, GW_HWNDPREV)) {
    if (window == other) return true;
  }
  return false;
}

// Some games go on top only after they came to the front. Only the window in front counts,
// so that two overlays do not keep pushing each other down.
void ComeBackOnTop() {
  HWND front = GetForegroundWindow();
  if (!front || !IsAboveUs(front)) return;
  StayOnTop();
  Say("The program in front went over the overlay. The overlay went back on top.");
}

// Reads only the place and the kind of the window, never its title or content.
void ReportFront() {
  if (g_report_in == 0 || --g_report_in > 0) return;
  HWND front = GetForegroundWindow();
  if (!front) return;
  RECT area = {};
  GetWindowRect(front, &area);
  MONITORINFO monitor = {};
  monitor.cbSize = sizeof(monitor);
  GetMonitorInfoW(MonitorFromWindow(front, MONITOR_DEFAULTTONEAREST), &monitor);
  const RECT& screen = monitor.rcMonitor;
  const bool fills = area.left <= screen.left && area.top <= screen.top &&
                     area.right >= screen.right && area.bottom >= screen.bottom;
  const bool on_top = (GetWindowLongPtrW(front, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0;
  std::printf("In front now: %s, %s. The overlay is %s it.\n",
              fills ? "fills the screen" : "a window", on_top ? "stays on top" : "ordinary",
              IsAboveUs(front) ? "UNDER" : "above");
  std::fflush(stdout);
}

void MoveBy(int right, int down) {
  RECT area;
  GetWindowRect(g_window, &area);
  SetWindowPos(g_window, nullptr, area.left + right, area.top + down, 0, 0,
               SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

void SetMoving(bool moving) {
  g_moving = moving;
  // Borrows the arrow keys from Windows, because taking the keyboard would push the game
  // out of the front. VK_LEFT, VK_UP, VK_RIGHT and VK_DOWN follow each other.
  for (int i = 0; i < 4; i++) {
    if (!moving) {
      UnregisterHotKey(g_window, kHotkeyLeft + i);
    } else if (!RegisterHotKey(g_window, kHotkeyLeft + i, 0, VK_LEFT + i)) {
      Say("Another program already uses an arrow key.");
    }
  }
  LONG_PTR style = GetWindowLongPtrW(g_window, GWL_EXSTYLE);
  style = moving ? style & ~WS_EX_TRANSPARENT : style | WS_EX_TRANSPARENT;
  SetWindowLongPtrW(g_window, GWL_EXSTYLE, style);
  Draw();
  Say(moving ? "Moving: drag the overlay, or use the arrow keys." : "Fixed: clicks go to the game.");
}

void SetHiddenFromCapture(bool hidden) {
  if (!SetWindowDisplayAffinity(g_window, hidden ? WDA_EXCLUDEFROMCAPTURE : WDA_NONE)) {
    std::printf("Windows refused to change it for screen shares: error %lu\n", GetLastError());
    std::fflush(stdout);
    return;
  }
  g_hidden_from_capture = hidden;
  Say(hidden ? "Hidden from screen shares and recordings."
             : "Shown in screen shares and recordings.");
}

// Asks Windows about the screen, not the game about itself.
void ReportScreenState() {
  QUERY_USER_NOTIFICATION_STATE state;
  if (FAILED(SHQueryUserNotificationState(&state)) || state == g_screen_state) return;
  g_screen_state = state;
  if (state == QUNS_RUNNING_D3D_FULL_SCREEN) {
    Say("Windows says: a game has the screen to itself (exclusive full screen).");
  } else if (state == QUNS_BUSY) {
    Say("Windows says: a program fills the screen, as an ordinary window.");
  } else {
    Say("Windows says: nothing fills the screen.");
  }
}

void Tick() {
  g_ticks++;
  ReportScreenState();
  if (IsWindowVisible(g_window)) ComeBackOnTop();
  ReportFront();
  if (g_ticks % 3 != 0 || !IsWindowVisible(g_window)) return;
  g_people[1].talking = !g_people[1].talking;
  g_people[2].talking = !g_people[1].talking;
  Draw();
}

LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_HOTKEY:
      if (wparam == kHotkeyShow) {
        const bool visible = IsWindowVisible(window);
        ShowWindow(window, visible ? SW_HIDE : SW_SHOWNOACTIVATE);
        if (!visible) StayOnTop();
        Say(visible ? "Overlay off." : "Overlay on.");
      } else if (wparam == kHotkeyMove) {
        SetMoving(!g_moving);
      } else if (wparam == kHotkeyCapture) {
        SetHiddenFromCapture(!g_hidden_from_capture);
      } else if (wparam == kHotkeyQuit) {
        DestroyWindow(window);
      } else if (wparam == kHotkeyLeft || wparam == kHotkeyRight) {
        MoveBy(wparam == kHotkeyLeft ? -kStep : kStep, 0);
      } else if (wparam == kHotkeyUp || wparam == kHotkeyDown) {
        MoveBy(0, wparam == kHotkeyUp ? -kStep : kStep);
      }
      return 0;
    case WM_TIMER:
      Tick();
      return 0;
    case WM_NCHITTEST:
      return g_moving ? HTCAPTION : HTTRANSPARENT;
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_DPICHANGED:
      Draw();
      return 0;
    case WM_DESTROY:
      PostQuitMessage(0);
      return 0;
  }
  return DefWindowProcW(window, message, wparam, lparam);
}

}  // namespace

int main() {
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  Gdiplus::GdiplusStartupInput input;
  ULONG_PTR gdiplus = 0;
  if (Gdiplus::GdiplusStartup(&gdiplus, &input, nullptr) != Gdiplus::Ok) return 1;

  WNDCLASSW window_class = {};
  window_class.lpfnWndProc = WindowProc;
  window_class.hInstance = GetModuleHandleW(nullptr);
  window_class.lpszClassName = kOverlayClass;
  window_class.hCursor = LoadCursor(nullptr, IDC_SIZEALL);
  RegisterClassW(&window_class);
  g_window = CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW,
      kOverlayClass, L"Null9 overlay trial", WS_POPUP, kMargin, kMargin, kWidth, kRowHeight,
      nullptr, nullptr, window_class.hInstance, nullptr);
  if (!g_window) return 1;

  const struct {
    int id;
    UINT key;
  } hotkeys[] = {{kHotkeyShow, VK_F8},
                 {kHotkeyMove, VK_F9},
                 {kHotkeyCapture, VK_F10},
                 {kHotkeyQuit, VK_F11}};
  for (const auto& hotkey : hotkeys) {
    if (!RegisterHotKey(g_window, hotkey.id, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, hotkey.key)) {
      std::printf("Another program already uses Ctrl+Alt+F%u.\n", hotkey.key - VK_F1 + 1);
    }
  }

  Draw();
  ShowWindow(g_window, SW_SHOWNOACTIVATE);
  HWINEVENTHOOK hook = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, nullptr,
                                       FrontChanged, 0, 0, WINEVENT_OUTOFCONTEXT);
  SetTimer(g_window, kTimer, 300, nullptr);
  Say("Null9 overlay trial. The people in it are made up.\n"
      "  Ctrl+Alt+F8   overlay on or off\n"
      "  Ctrl+Alt+F9   move it, then again to fix it in place\n"
      "  Ctrl+Alt+F10  hide it from screen shares and recordings, or show it there\n"
      "  Ctrl+Alt+F11  quit");

  MSG message;
  while (GetMessageW(&message, nullptr, 0, 0) > 0) {
    TranslateMessage(&message);
    DispatchMessageW(&message);
  }
  if (hook) UnhookWinEvent(hook);
  Gdiplus::GdiplusShutdown(gdiplus);
  return 0;
}
