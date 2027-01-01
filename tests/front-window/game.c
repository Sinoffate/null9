// A window like that of an older Windows game: no frame, as large as the screen, always drawing.
#include <windows.h>

static LRESULT CALLBACK handle(HWND window, UINT message, WPARAM wide, LPARAM low) {
  if (message == WM_DESTROY) PostQuitMessage(0);
  return DefWindowProcA(window, message, wide, low);
}

int WINAPI WinMain(HINSTANCE program, HINSTANCE before, LPSTR line, int show) {
  WNDCLASSA kind = {.lpfnWndProc = handle, .hInstance = program, .lpszClassName = "Game"};
  RegisterClassA(&kind);
  HWND window = CreateWindowExA(WS_EX_APPWINDOW, "Game", "Windows game", WS_POPUP | WS_VISIBLE, 0,
                                0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN),
                                NULL, NULL, program, NULL);
  SetForegroundWindow(window);
  for (int step = 0;; step++) {
    MSG message;
    while (PeekMessageA(&message, NULL, 0, 0, PM_REMOVE)) {
      if (message.message == WM_QUIT) return 0;
      DispatchMessageA(&message);
    }
    HDC context = GetDC(window);
    RECT all;
    GetClientRect(window, &all);
    HBRUSH color = CreateSolidBrush(RGB(step % 256, 60, 90));
    FillRect(context, &all, color);
    DeleteObject(color);
    ReleaseDC(window, context);
    Sleep(16);
  }
}
