#include "tray.h"

#include <windowsx.h>

#include "resource.h"

namespace {

// Only a hidden window has this property.
constexpr wchar_t kHidden[] = L"Null9.HiddenInTray";

constexpr UINT kIconId = 1;
constexpr UINT kOpenEntry = 1;
constexpr UINT kQuitEntry = 2;
constexpr UINT kStopCameraEntry = 3;

// Named messages, because Flutter's plugins may use any number for theirs.
UINT IconMessage() {
  static const UINT message = RegisterWindowMessage(L"Null9.TrayIcon");
  return message;
}

UINT OpenMessage() {
  static const UINT message = RegisterWindowMessage(L"Null9.OpenFromTray");
  return message;
}

// Windows sends this when the taskbar starts, also after it crashed.
UINT TaskbarMessage() {
  static const UINT message = RegisterWindowMessage(L"TaskbarCreated");
  return message;
}

}  // namespace

bool Tray::OpenOther(const wchar_t* window_class) {
  HWND window = nullptr;
  while ((window = FindWindowEx(nullptr, window, window_class, nullptr))) {
    if (!GetProp(window, kHidden)) continue;
    DWORD process = 0;
    GetWindowThreadProcessId(window, &process);
    AllowSetForegroundWindow(process);
    // A copy that hangs must not keep the person from starting a new one.
    DWORD_PTR answer = 0;
    if (SendMessageTimeout(window, OpenMessage(), 0, 0, SMTO_ABORTIFHUNG, 2000,
                           &answer) &&
        answer == TRUE) {
      return true;
    }
  }
  return false;
}

void Tray::Stop() {
  on_stop_camera_ = nullptr;
  RemoveIcon();
  if (window_) RemoveProp(window_, kHidden);
  window_ = nullptr;
}

void Tray::Set(bool minimizes, bool closes) {
  minimizes_ = minimizes;
  closes_ = closes;
  if (minimizes_ || closes_) {
    AddIcon();
  } else if (!GetProp(window_, kHidden)) {
    RemoveIcon();
  }
}

void Tray::Open() {
  RemoveProp(window_, kHidden);
  if (!IsWindowVisible(window_)) ShowWindow(window_, SW_SHOW);
  if (IsIconic(window_)) ShowWindow(window_, SW_RESTORE);
  SetForegroundWindow(window_);
}

std::optional<LRESULT> Tray::OnMessage(UINT message, WPARAM wparam,
                                       LPARAM lparam) {
  if (!window_) return std::nullopt;

  switch (message) {
    case WM_SYSCOMMAND:
      // Windows uses the last four bits itself.
      if ((wparam & 0xFFF0) == SC_MINIMIZE && minimizes_ && Hide()) return 0;
      return std::nullopt;
    case WM_ENDSESSION:
      // Windows shuts down, or an installer wants to replace the app. The
      // installer closes the window after this.
      is_ending_ = wparam != FALSE;
      return std::nullopt;
    case WM_CLOSE:
      if (!is_ending_ && closes_ && Hide()) return 0;
      return std::nullopt;
  }

  if (message == OpenMessage()) {
    Open();
    return TRUE;
  }
  if (message == TaskbarMessage()) {
    has_icon_ = false;
    const bool is_hidden = GetProp(window_, kHidden) != nullptr;
    if ((minimizes_ || closes_ || is_hidden) && !AddIcon() && is_hidden) Open();
    return std::nullopt;
  }
  if (message == IconMessage()) {
    switch (LOWORD(lparam)) {
      case NIN_SELECT:
      case NIN_KEYSELECT:
        Open();
        break;
      case WM_CONTEXTMENU:
        ShowMenu(GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam));
        break;
    }
    return 0;
  }
  return std::nullopt;
}

NOTIFYICONDATA Tray::Data() const {
  NOTIFYICONDATA data = {sizeof(data)};
  data.hWnd = window_;
  data.uID = kIconId;
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = IconMessage();
  // Shared, so Windows frees it.
  data.hIcon = static_cast<HICON>(
      LoadImage(GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON),
                IMAGE_ICON, GetSystemMetrics(SM_CXSMICON),
                GetSystemMetrics(SM_CYSMICON), LR_SHARED));
  wcscpy_s(data.szTip, L"Null9");
  data.uVersion = NOTIFYICON_VERSION_4;
  return data;
}

bool Tray::AddIcon() {
  NOTIFYICONDATA data = Data();
  // The taskbar may have lost it.
  if (has_icon_ && Shell_NotifyIcon(NIM_MODIFY, &data)) return true;
  has_icon_ = Shell_NotifyIcon(NIM_ADD, &data) &&
              Shell_NotifyIcon(NIM_SETVERSION, &data);
  return has_icon_;
}

void Tray::RemoveIcon() {
  if (!has_icon_) return;
  NOTIFYICONDATA data = Data();
  Shell_NotifyIcon(NIM_DELETE, &data);
  has_icon_ = false;
}

bool Tray::Hide() {
  if (!AddIcon()) return false;
  SetProp(window_, kHidden, reinterpret_cast<HANDLE>(1));
  ShowWindow(window_, SW_HIDE);
  return true;
}

void Tray::ShowMenu(int x, int y) {
  HMENU menu = CreatePopupMenu();
  if (on_stop_camera_) {
    AppendMenu(menu, MF_STRING | MF_GRAYED, 0, L"Others see you");
    AppendMenu(menu, MF_STRING, kStopCameraEntry, L"Stop camera");
  }
  AppendMenu(menu, MF_STRING, kOpenEntry, L"Open Null9");
  AppendMenu(menu, MF_STRING, kQuitEntry, L"Quit Null9");
  SetMenuDefaultItem(menu, kOpenEntry, FALSE);
  // Without this, the menu stays open when the person clicks elsewhere.
  SetForegroundWindow(window_);
  const UINT entry = TrackPopupMenuEx(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, x, y, window_,
      nullptr);
  DestroyMenu(menu);
  if (entry == kOpenEntry) {
    Open();
  } else if (entry == kStopCameraEntry) {
    // It may have gone off while the menu was open.
    // A copy, because it may be taken away before it returns.
    if (const auto stop = on_stop_camera_) stop();
  } else if (entry == kQuitEntry) {
    // The same way as without a tray.
    is_ending_ = true;
    PostMessage(window_, WM_CLOSE, 0, 0);
  }
}
