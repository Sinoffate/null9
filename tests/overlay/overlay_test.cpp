// Plays the part of a game, starts overlay-trial.exe over it, and looks at the screen.
// It presses real keys and moves the mouse, so leave the computer alone while it runs.

#include <d3d11.h>
#include <dxgi1_5.h>
#include <windows.h>

#include <GL/gl.h>

#include <psapi.h>
#include <shellapi.h>

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <set>
#include <string>
#include <vector>

#include "overlay_trial.h"

namespace {

constexpr float kGameColour[4] = {0.0f, 0.5f, 0.5f, 1.0f};  // 0, 128, 128
constexpr int kRounds = 4;
constexpr double kRoundSeconds = 1.2;

enum class Kind { kWindow, kBorderless, kBorderlessTopmost, kBorderlessOld, kExclusive, kOpenGl };

struct Mode {
  Kind kind;
  const char* name;
};

int g_failed = 0;
HANDLE g_overlay_process = nullptr;
int g_clicks = 0;
int g_letters = 0;
int g_arrows = 0;

void Check(const char* what, bool passed) {
  std::printf("  %s  %s\n", passed ? "pass" : "FAIL", what);
  std::fflush(stdout);
  if (!passed) g_failed++;
}

[[noreturn]] void Stop(const char* why, HRESULT result = S_OK) {
  std::printf("Stopped: %s (0x%08lx)\n", why, static_cast<unsigned long>(result));
  std::fflush(stdout);
  if (g_overlay_process) TerminateProcess(g_overlay_process, 1);
  std::exit(1);
}

double Now() {
  LARGE_INTEGER count, frequency;
  QueryPerformanceCounter(&count);
  QueryPerformanceFrequency(&frequency);
  return static_cast<double>(count.QuadPart) / frequency.QuadPart;
}

LRESULT CALLBACK GameProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == WM_LBUTTONDOWN) g_clicks++;
  if (message == WM_KEYDOWN && wparam == 'W') g_letters++;
  if (message == WM_KEYDOWN && wparam == VK_RIGHT) g_arrows++;
  return DefWindowProcW(window, message, wparam, lparam);
}

class Game {
 public:
  explicit Game(Kind kind) : kind_(kind) {
    const bool windowed = kind == Kind::kWindow;
    const int width = GetSystemMetrics(SM_CXSCREEN);
    const int height = GetSystemMetrics(SM_CYSCREEN);
    window_ = CreateWindowExW(0, L"FakeGame",
                              L"Fake game", windowed ? WS_OVERLAPPEDWINDOW : WS_POPUP, 0, 0,
                              windowed ? width * 3 / 4 : width, windowed ? height * 3 / 4 : height,
                              nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
    ShowWindow(window_, SW_SHOW);
    if (kind == Kind::kOpenGl) {
      CreateOpenGl();
    } else {
      CreateSwapChain();
    }
    RunFor(0.3);
  }

  ~Game() {
    if (kind_ == Kind::kOpenGl) {
      wglMakeCurrent(nullptr, nullptr);
      wglDeleteContext(open_gl_);
      ReleaseDC(window_, canvas_);
    } else {
      if (kind_ == Kind::kExclusive) swap_chain_->SetFullscreenState(FALSE, nullptr);
      view_->Release();
      swap_chain_->Release();
      context_->Release();
      device_->Release();
    }
    DestroyWindow(window_);
  }

  // Clicks on itself, because Windows does not let a program take the front by itself.
  void ComeToFront() {
    RECT area;
    GetWindowRect(window_, &area);
    SetCursorPos((area.left + area.right) / 2, (area.top + area.bottom) / 2);
    MouseButton(true);
    MouseButton(false);
    RunFor(0.3);
  }

  // Games made with older versions of SDL do this only after they came to the front.
  void GoOnTop() {
    SetWindowPos(window_, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
    RunFor(1.0);
  }

  bool TakeScreen() {
    if (FAILED(swap_chain_->SetFullscreenState(TRUE, nullptr))) return false;
    view_->Release();
    view_ = nullptr;
    Require(swap_chain_->ResizeBuffers(0, 0, 0, DXGI_FORMAT_UNKNOWN, 0), "ResizeBuffers");
    CreateView();
    RunFor(1.0);
    return HasScreen();
  }

  bool HasScreen() {
    BOOL full = FALSE;
    return SUCCEEDED(swap_chain_->GetFullscreenState(&full, nullptr)) && full;
  }

  bool InFront() { return GetForegroundWindow() == window_; }

  // Draws as fast as it can, and returns the time for one frame in milliseconds.
  double RunFor(double seconds) {
    const double start = Now();
    int frames = 0;
    do {
      MSG message;
      while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
      }
      if (kind_ == Kind::kOpenGl) {
        glClear(GL_COLOR_BUFFER_BIT);
        SwapBuffers(canvas_);
      } else {
        context_->ClearRenderTargetView(view_, kGameColour);
        swap_chain_->Present(0, tearing_ ? DXGI_PRESENT_ALLOW_TEARING : 0);
      }
      frames++;
    } while (Now() - start < seconds);
    return (Now() - start) * 1000 / frames;
  }

  static void MouseButton(bool down) {
    INPUT input = {};
    input.type = INPUT_MOUSE;
    input.mi.dwFlags = down ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP;
    SendInput(1, &input, sizeof(input));
  }

  static void Key(WORD key, bool down) {
    INPUT input = {};
    input.type = INPUT_KEYBOARD;
    input.ki.wVk = key;
    input.ki.wScan = static_cast<WORD>(MapVirtualKeyW(key, MAPVK_VK_TO_VSC));
    input.ki.dwFlags = down ? 0 : KEYEVENTF_KEYUP;
    SendInput(1, &input, sizeof(input));
  }

  void Hotkey(WORD key) {
    Key(VK_CONTROL, true);
    Key(VK_MENU, true);
    Key(key, true);
    Key(key, false);
    Key(VK_MENU, false);
    Key(VK_CONTROL, false);
    RunFor(0.4);
  }

  static void Require(HRESULT result, const char* what) {
    if (FAILED(result)) Stop(what, result);
  }

  static void DescribeGraphics() {
    IDXGIFactory1* factory = nullptr;
    IDXGIAdapter1* adapter = nullptr;
    Require(CreateDXGIFactory1(IID_PPV_ARGS(&factory)), "CreateDXGIFactory1");
    if (SUCCEEDED(factory->EnumAdapters1(0, &adapter))) {
      DXGI_ADAPTER_DESC1 about;
      adapter->GetDesc1(&about);
      std::printf("Graphics: %ls\n", about.Description);
      adapter->Release();
    }
    factory->Release();
  }

 private:
  void CreateOpenGl() {
    canvas_ = GetDC(window_);
    PIXELFORMATDESCRIPTOR about = {};
    about.nSize = sizeof(about);
    about.nVersion = 1;
    about.dwFlags = PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER;
    about.iPixelType = PFD_TYPE_RGBA;
    about.cColorBits = 24;
    if (!SetPixelFormat(canvas_, ChoosePixelFormat(canvas_, &about), &about)) {
      Stop("SetPixelFormat");
    }
    open_gl_ = wglCreateContext(canvas_);
    if (!open_gl_ || !wglMakeCurrent(canvas_, open_gl_)) Stop("wglCreateContext");
    // Do not wait for the screen, where the graphics driver lets a program choose.
    using SwapInterval = BOOL(WINAPI*)(int);
    if (auto swap_interval = reinterpret_cast<SwapInterval>(
            reinterpret_cast<void*>(wglGetProcAddress("wglSwapIntervalEXT")))) {
      swap_interval(0);
    }
    glClearColor(kGameColour[0], kGameColour[1], kGameColour[2], kGameColour[3]);
  }

  void CreateSwapChain() {
    const D3D_DRIVER_TYPE drivers[] = {D3D_DRIVER_TYPE_HARDWARE, D3D_DRIVER_TYPE_WARP};
    HRESULT result = E_FAIL;
    for (D3D_DRIVER_TYPE driver : drivers) {
      result = D3D11CreateDevice(nullptr, driver, nullptr, 0, nullptr, 0, D3D11_SDK_VERSION,
                                 &device_, nullptr, &context_);
      if (SUCCEEDED(result)) break;
    }
    Require(result, "D3D11CreateDevice");

    IDXGIDevice* dxgi = nullptr;
    IDXGIAdapter* adapter = nullptr;
    IDXGIFactory5* factory = nullptr;
    Require(device_->QueryInterface(IID_PPV_ARGS(&dxgi)), "IDXGIDevice");
    Require(dxgi->GetAdapter(&adapter), "GetAdapter");
    Require(adapter->GetParent(IID_PPV_ARGS(&factory)), "IDXGIFactory5");

    // Newer games hand their picture over ("flip"). Older ones have it copied.
    const bool flip = kind_ != Kind::kBorderlessOld && kind_ != Kind::kExclusive;
    BOOL tearing = FALSE;
    factory->CheckFeatureSupport(DXGI_FEATURE_PRESENT_ALLOW_TEARING, &tearing, sizeof(tearing));
    tearing_ = flip && tearing;

    DXGI_SWAP_CHAIN_DESC1 about = {};
    about.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    about.SampleDesc.Count = 1;
    about.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    about.BufferCount = flip ? 3 : 1;
    about.SwapEffect = flip ? DXGI_SWAP_EFFECT_FLIP_DISCARD : DXGI_SWAP_EFFECT_DISCARD;
    about.Flags = tearing_ ? DXGI_SWAP_CHAIN_FLAG_ALLOW_TEARING : 0;
    Require(factory->CreateSwapChainForHwnd(device_, window_, &about, nullptr, nullptr,
                                            &swap_chain_),
            "CreateSwapChainForHwnd");
    factory->MakeWindowAssociation(window_, DXGI_MWA_NO_ALT_ENTER);
    factory->Release();
    adapter->Release();
    dxgi->Release();
    CreateView();
  }

  void CreateView() {
    ID3D11Texture2D* buffer = nullptr;
    Require(swap_chain_->GetBuffer(0, IID_PPV_ARGS(&buffer)), "GetBuffer");
    Require(device_->CreateRenderTargetView(buffer, nullptr, &view_), "CreateRenderTargetView");
    buffer->Release();
  }

  Kind kind_;
  HWND window_ = nullptr;
  HDC canvas_ = nullptr;
  HGLRC open_gl_ = nullptr;
  ID3D11Device* device_ = nullptr;
  ID3D11DeviceContext* context_ = nullptr;
  IDXGISwapChain1* swap_chain_ = nullptr;
  ID3D11RenderTargetView* view_ = nullptr;
  bool tearing_ = false;
};

// The part of an area on the screen that has the game's colour, from 0 to 1.
double GamePart(const RECT& area, const char* save_as = nullptr) {
  const int width = area.right - area.left;
  const int height = area.bottom - area.top;
  HDC screen = GetDC(nullptr);
  HDC memory = CreateCompatibleDC(screen);
  BITMAPINFO info = {};
  info.bmiHeader.biSize = sizeof(info.bmiHeader);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  void* bits = nullptr;
  HBITMAP bitmap = CreateDIBSection(screen, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  HGDIOBJ previous = SelectObject(memory, bitmap);
  BitBlt(memory, 0, 0, width, height, screen, area.left, area.top, SRCCOPY | CAPTUREBLT);
  GdiFlush();
  const auto* pixel = static_cast<const unsigned char*>(bits);
  int same = 0;
  for (int i = 0; i < width * height; i++, pixel += 4) {
    same += std::abs(pixel[0] - 128) < 12 && std::abs(pixel[1] - 128) < 12 && pixel[2] < 12;
  }
  if (save_as) {
    if (FILE* file = std::fopen(save_as, "wb")) {
      BITMAPFILEHEADER header = {};
      header.bfType = 0x4D42;
      header.bfOffBits = sizeof(header) + sizeof(info.bmiHeader);
      header.bfSize = header.bfOffBits + width * height * 4;
      std::fwrite(&header, sizeof(header), 1, file);
      std::fwrite(&info.bmiHeader, sizeof(info.bmiHeader), 1, file);
      std::fwrite(bits, 4, static_cast<size_t>(width) * height, file);
      std::fclose(file);
    }
  }
  SelectObject(memory, previous);
  DeleteObject(bitmap);
  DeleteDC(memory);
  ReleaseDC(nullptr, screen);
  return static_cast<double>(same) / (width * height);
}

std::set<std::wstring> LoadedFiles() {
  HMODULE modules[1024];
  DWORD bytes = 0;
  std::set<std::wstring> names;
  EnumProcessModules(GetCurrentProcess(), modules, sizeof(modules), &bytes);
  for (DWORD i = 0; i < std::min<DWORD>(bytes / sizeof(HMODULE), 1024); i++) {
    wchar_t path[MAX_PATH] = {};
    GetModuleFileNameW(modules[i], path, MAX_PATH);
    names.insert(path);
  }
  return names;
}

std::wstring OwnFolder() {
  wchar_t path[MAX_PATH] = {};
  GetModuleFileNameW(nullptr, path, MAX_PATH);
  std::wstring folder = path;
  return folder.substr(0, folder.find_last_of(L'\\') + 1);
}

HWND StartOverlay(Game& game) {
  if (FindWindowW(kOverlayClass, nullptr)) Stop("the overlay is already running: quit it first");
  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION process = {};
  const std::wstring program = OwnFolder() + L"overlay-trial.exe";
  if (!CreateProcessW(program.c_str(), nullptr, nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr,
                      nullptr, &startup, &process)) {
    Stop("overlay-trial.exe did not start: keep both files in one folder");
  }
  CloseHandle(process.hThread);
  g_overlay_process = process.hProcess;
  HWND window = nullptr;
  for (int i = 0; i < 50 && !(window && IsWindowVisible(window)); i++) {
    game.RunFor(0.1);
    window = FindWindowW(kOverlayClass, nullptr);
  }
  if (!window) Stop("the overlay did not appear");
  game.RunFor(0.3);
  return window;
}

RECT Area(HWND window) {
  RECT area;
  GetWindowRect(window, &area);
  return area;
}

double Middle(std::vector<double> values) {
  std::sort(values.begin(), values.end());
  return (values[values.size() / 2] + values[(values.size() - 1) / 2]) / 2;
}

void MeasureCost(Game& game) {
  std::vector<double> off, on;
  for (int i = 0; i < kRounds; i++) {
    game.Hotkey(VK_F8);
    off.push_back(game.RunFor(kRoundSeconds));
    game.Hotkey(VK_F8);
    on.push_back(game.RunFor(kRoundSeconds));
  }
  std::printf("  time for one frame: %.3f ms without the overlay, %.3f ms with it\n", Middle(off),
              Middle(on));
}

void CheckMouse(Game& game, HWND overlay) {
  const RECT area = Area(overlay);
  const int x = (area.left + area.right) / 2;
  const int y = (area.top + area.bottom) / 2;

  g_clicks = g_letters = 0;
  SetCursorPos(x, y);
  Game::MouseButton(true);
  Game::MouseButton(false);
  // Never type into some other program.
  if (game.InFront()) {
    Game::Key('W', true);
    Game::Key('W', false);
  }
  game.RunFor(0.3);
  Check("a click on the overlay goes to the game", g_clicks == 1);
  Check("a key goes to the game", g_letters == 1);

  game.Hotkey(VK_F9);
  g_clicks = 0;
  SetCursorPos(x, y);
  Game::MouseButton(true);
  game.RunFor(0.2);
  for (int step = 1; step <= 8; step++) {
    SetCursorPos(x + step * 10, y + step * 5);
    game.RunFor(0.05);
  }
  Game::MouseButton(false);
  game.RunFor(0.3);
  const RECT moved = Area(overlay);
  Check("the overlay can be dragged when it is being moved",
        moved.left - area.left > 40 && moved.top - area.top > 20);
  Check("those clicks do not reach the game", g_clicks == 0);
  g_arrows = 0;
  Game::Key(VK_RIGHT, true);
  Game::Key(VK_RIGHT, false);
  game.RunFor(0.3);
  Check("an arrow key moves it too", Area(overlay).left > moved.left);
  Check("that arrow key does not reach the game", g_arrows == 0);
  Check("the game stays in front while it is moved", game.InFront());
  game.Hotkey(VK_F9);
  Game::Key(VK_RIGHT, true);
  Game::Key(VK_RIGHT, false);
  game.RunFor(0.3);
  Check("arrow keys go to the game again afterwards", g_arrows == 1);
  g_clicks = 0;
  const RECT now = Area(overlay);
  SetCursorPos((now.left + now.right) / 2, (now.top + now.bottom) / 2);
  Game::MouseButton(true);
  Game::MouseButton(false);
  game.RunFor(0.3);
  Check("clicks go to the game again afterwards", g_clicks == 1);
}

void CheckCapture(Game& game, HWND overlay) {
  // The title bar of a game in a window can lie under the overlay, so compare with this.
  game.Hotkey(VK_F8);
  const double without = GamePart(Area(overlay));
  game.Hotkey(VK_F8);
  game.Hotkey(VK_F10);
  Check("hidden from a screen share: the share shows the game there",
        GamePart(Area(overlay)) > without - 0.01);
  Check("hidden from a screen share: still on for the player", IsWindowVisible(overlay));
  game.Hotkey(VK_F10);
  Check("shown again in a screen share", GamePart(Area(overlay)) < 0.5);
}

// Windows loads some of its own files when a program first gets a click or a key. Doing
// that once without the overlay keeps them apart from anything the overlay might add.
void WarmUp() {
  const auto before = LoadedFiles();
  Game game(Kind::kWindow);
  game.ComeToFront();
  if (!game.InFront()) Stop("the fake game could not come to the front");
  Game::Key('W', true);
  Game::Key('W', false);
  game.Hotkey(VK_F8);
  GamePart({0, 0, 100, 100});
  game.RunFor(2.0);
  std::printf("Files loaded before any overlay ran:\n");
  for (const auto& name : LoadedFiles()) {
    if (!before.count(name)) std::printf("  %ls\n", name.c_str());
  }
}

const char* ScreenState() {
  QUERY_USER_NOTIFICATION_STATE state;
  if (FAILED(SHQueryUserNotificationState(&state))) return "nothing, it failed";
  if (state == QUNS_RUNNING_D3D_FULL_SCREEN) return "a game has the screen to itself";
  if (state == QUNS_BUSY) return "a program fills the screen";
  if (state == QUNS_ACCEPTS_NOTIFICATIONS) return "nothing fills the screen";
  return "something else";
}

void Try(const Mode& mode) {
  std::printf("\n%s\n", mode.name);
  Game game(mode.kind);
  game.ComeToFront();
  if (!game.InFront()) Stop("the fake game could not come to the front");
  if (mode.kind == Kind::kExclusive && !game.TakeScreen()) {
    std::printf("  not tried: this computer gives no program the screen to itself\n");
    return;
  }

  // The rest of the screen proves that the picture we look at really is the game's.
  const RECT beside = {500, 200, 600, 300};
  GamePart(beside);
  const auto before = LoadedFiles();
  HWND overlay = StartOverlay(game);
  if (mode.kind == Kind::kBorderlessTopmost || mode.kind == Kind::kOpenGl) game.GoOnTop();

  if (GamePart(beside) < 0.98) {
    std::printf("  a screen capture does not show the game here, so look at the screen yourself\n");
  } else {
    const std::string picture = std::string("overlay-") + std::to_string(static_cast<int>(mode.kind)) + ".bmp";
    const RECT corner = {0, 0, 640, 360};
    GamePart(corner, picture.c_str());
    const bool shown = GamePart(Area(overlay)) < 0.5;
    if (mode.kind == Kind::kExclusive) {
      std::printf("  a screen capture %s the overlay over the game\n", shown ? "shows" : "does not show");
    } else {
      Check("the overlay shows over the game", shown);
      CheckCapture(game, overlay);
    }
  }
  std::printf("  Windows tells other programs: %s\n", ScreenState());
  Check("the game stays in front", game.InFront());
  if (mode.kind == Kind::kExclusive) {
    Check("the game keeps the screen to itself", game.HasScreen());
  } else {
    CheckMouse(game, overlay);
  }
  MeasureCost(game);

  std::vector<std::wstring> added;
  for (const auto& name : LoadedFiles()) {
    if (!before.count(name)) added.push_back(name);
  }
  for (const auto& name : added) std::printf("  loaded meanwhile: %ls\n", name.c_str());
  Check("nothing was added to the game's process", added.empty());

  game.Hotkey(VK_F11);
  const bool ended = WaitForSingleObject(g_overlay_process, 3000) == WAIT_OBJECT_0;
  Check("the overlay quits", ended);
  if (!ended) TerminateProcess(g_overlay_process, 1);
  CloseHandle(g_overlay_process);
  g_overlay_process = nullptr;
}

// Windows quietly turns most full screen games into ordinary windows. This setting, the
// same as "Disable full-screen optimizations" in a game's properties, stops that.
int TryRealExclusive() {
  SetEnvironmentVariableW(L"__COMPAT_LAYER", L"DISABLEDXMAXIMIZEDWINDOWEDMODE");
  wchar_t path[MAX_PATH] = {};
  GetModuleFileNameW(nullptr, path, MAX_PATH);
  std::wstring command = L"\"" + std::wstring(path) + L"\" --really-exclusive";
  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION process = {};
  if (!CreateProcessW(path, &command[0], nullptr, nullptr, FALSE, 0, nullptr, nullptr, &startup,
                      &process)) {
    return 1;
  }
  WaitForSingleObject(process.hProcess, INFINITE);
  DWORD code = 1;
  GetExitCodeProcess(process.hProcess, &code);
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  return static_cast<int>(code);
}

}  // namespace

int main(int count, char** words) {
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  WNDCLASSW window_class = {};
  window_class.lpfnWndProc = GameProc;
  window_class.hInstance = GetModuleHandleW(nullptr);
  window_class.lpszClassName = L"FakeGame";
  window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
  RegisterClassW(&window_class);

  if (count > 1 && std::strcmp(words[1], "--really-exclusive") == 0) {
    WarmUp();
    Try({Kind::kExclusive, "Exclusive full screen, with full-screen optimizations off"});
    return g_failed ? 1 : 0;
  }

  std::printf("This takes about 2 minutes. Leave the mouse and keyboard alone.\n");
  Game::DescribeGraphics();
  std::printf("Screen: %d x %d\n", GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN));
  WarmUp();
  const Mode modes[] = {
      {Kind::kWindow, "In a window"},
      {Kind::kBorderless, "Borderless full screen, as newer games do it"},
      {Kind::kBorderlessTopmost, "Borderless full screen, and the game goes on top of the overlay"},
      {Kind::kBorderlessOld, "Borderless full screen, as older games do it"},
      {Kind::kOpenGl, "Full screen with OpenGL, and the game goes on top of the overlay"},
      {Kind::kExclusive, "Exclusive full screen, as Windows runs it by default"},
  };
  for (const Mode& mode : modes) Try(mode);
  std::fflush(stdout);
  if (TryRealExclusive() != 0) g_failed++;
  std::printf("\n%s\n", g_failed ? "Some checks failed." : "Every check passed.");
  return g_failed ? 1 : 0;
}
