// Checks the colors with known HDR pictures, and captures real windows and screens. On a
// computer with an HDR screen it checks that one too. Leave the mouse alone meanwhile.

#include <DirectXPackedVector.h>
#include <d3d11.h>
#include <windows.h>
#include <wrl/client.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "displays.h"
#include "hdr_share.h"
#include "to_sdr.h"

using Microsoft::WRL::ComPtr;

namespace {

int failures = 0;

void Check(bool is_right, const std::string& what) {
  std::printf("%s  %s\n", is_right ? "ok   " : "WRONG", what.c_str());
  if (!is_right) failures++;
}

void Need(HRESULT result, const char* what) {
  if (SUCCEEDED(result)) return;
  std::printf("WRONG  %s failed: 0x%08lx\n", what, static_cast<unsigned long>(result));
  std::exit(1);
}

struct Yuv {
  int y, u, v;
};

struct Picture {
  int width = 0;
  int height = 0;
  std::vector<uint8_t> y, u, v;

  void Take(const hdr_share::Planes& planes) {
    width = planes.width;
    height = planes.height;
    const auto copy = [](std::vector<uint8_t>& to, const uint8_t* from, int stride, int w, int h) {
      to.clear();
      for (int row = 0; row < h; row++) {
        to.insert(to.end(), from + row * stride, from + row * stride + w);
      }
    };
    copy(y, planes.y, planes.y_stride, width, height);
    copy(u, planes.u, planes.u_stride, (width + 1) / 2, (height + 1) / 2);
    copy(v, planes.v, planes.v_stride, (width + 1) / 2, (height + 1) / 2);
  }

  Yuv At(int x, int row) const {
    const size_t quarter = static_cast<size_t>(row / 2) * ((width + 1) / 2) + x / 2;
    return {y[static_cast<size_t>(row) * width + x], u[quarter], v[quarter]};
  }
};

void CheckColor(const std::string& what, Yuv got, Yuv wanted, int may_differ) {
  const bool is_right = std::abs(got.y - wanted.y) <= may_differ &&
                        std::abs(got.u - wanted.u) <= may_differ &&
                        std::abs(got.v - wanted.v) <= may_differ;
  Check(is_right, what + ": " + std::to_string(got.y) + " " + std::to_string(got.u) + " " +
                      std::to_string(got.v) + ", wanted " + std::to_string(wanted.y) + " " +
                      std::to_string(wanted.u) + " " + std::to_string(wanted.v));
}

struct Color {
  float r, g, b;
};

ComPtr<ID3D11Device> MakeDevice(D3D_DRIVER_TYPE type) {
  ComPtr<ID3D11Device> device;
  Need(D3D11CreateDevice(nullptr, type, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0,
                         D3D11_SDK_VERSION, &device, nullptr, nullptr),
       "Starting Direct3D");
  return device;
}

ComPtr<ID3D11Texture2D> MakeHdrPicture(ID3D11Device* device, int width, int height,
                                       const std::vector<Color>& pixels) {
  std::vector<DirectX::PackedVector::HALF> halves;
  for (const auto& pixel : pixels) {
    for (const float part : {pixel.r, pixel.g, pixel.b, 1.0f}) {
      halves.push_back(DirectX::PackedVector::XMConvertFloatToHalf(part));
    }
  }
  const CD3D11_TEXTURE2D_DESC about(DXGI_FORMAT_R16G16B16A16_FLOAT, width, height, 1, 1);
  const D3D11_SUBRESOURCE_DATA data = {halves.data(), static_cast<UINT>(width) * 8, 0};
  ComPtr<ID3D11Texture2D> texture;
  Need(device->CreateTexture2D(&about, &data, &texture), "Making a picture");
  return texture;
}

// One color everywhere.
Yuv Convert(ID3D11Device* device, hdr_share::ToSdr& to_sdr, Color color,
            hdr_share::Brightness brightness) {
  Picture picture;
  const auto hdr = MakeHdrPicture(device, 4, 4, std::vector<Color>(16, color));
  to_sdr.Convert(hdr.Get(), 4, 4, brightness,
                 [&](const hdr_share::Planes& planes) { picture.Take(planes); });
  return picture.At(1, 1);
}

// The wanted numbers come from a separate calculation in Python, not from this code.
void TestColors() {
  std::printf("\nColors, on a screen with white at 200 nits and at most 1000:\n");
  const auto device = MakeDevice(D3D_DRIVER_TYPE_WARP);
  hdr_share::ToSdr to_sdr(device.Get());
  const hdr_share::Brightness screen = {200, 1000};
  const float nan = std::numeric_limits<float>::quiet_NaN();
  const float infinite = std::numeric_limits<float>::infinity();
  const struct {
    const char* what;
    Color color;
    Yuv wanted;
  } cases[] = {
      {"Black", {0, 0, 0}, {16, 128, 128}},
      {"Middle gray stays as it is", {0.53965f, 0.53965f, 0.53965f}, {126, 128, 128}},
      {"Light gray stays as it is", {1.25f, 1.25f, 1.25f}, {177, 128, 128}},
      {"Red stays as it is", {1.25f, 0, 0}, {64, 100, 211}},
      {"Ordinary white", {2.5f, 2.5f, 2.5f}, {223, 128, 128}},
      {"Twice as bright as white", {5, 5, 5}, {232, 128, 128}},
      {"As bright as the screen goes", {12.5f, 12.5f, 12.5f}, {235, 128, 128}},
      {"Brighter than the screen goes", {100, 100, 100}, {235, 128, 128}},
      {"A bright orange light stays orange", {7.5f, 3, 0.3f}, {172, 66, 173}},
      {"A bright blue light stays blue", {0, 0, 7.5f}, {41, 240, 110}},
      {"A green that only HDR screens have", {-0.7345f, 1.416125f, -0.12575f}, {117, 120, 54}},
      {"Less than black", {-1, -1, -1}, {16, 128, 128}},
      {"Not a number", {nan, nan, nan}, {16, 128, 128}},
      {"Infinite", {infinite, infinite, infinite}, {235, 128, 128}},
  };
  for (const auto& one : cases) {
    CheckColor(one.what, Convert(device.Get(), to_sdr, one.color, screen), one.wanted, 1);
  }
  CheckColor("White on a screen without HDR", Convert(device.Get(), to_sdr, {1, 1, 1}, {80, 80}),
             {235, 128, 128}, 1);

  int previous = 0;
  int levels = 0;
  bool only_goes_up = true;
  for (int i = 0; i <= 100; i++) {
    const float light = 2.5f + 10.0f * static_cast<float>(i) / 100;
    const int y = Convert(device.Get(), to_sdr, {light, light, light}, screen).y;
    only_goes_up = only_goes_up && y >= previous;
    if (y != previous) levels++;
    previous = y;
  }
  Check(only_goes_up && levels >= 10, "Lights brighter than white keep " +
                                          std::to_string(levels) + " steps between them");
}

void TestShapes() {
  std::printf("\nShapes:\n");
  const auto device = MakeDevice(D3D_DRIVER_TYPE_WARP);
  hdr_share::ToSdr to_sdr(device.Get());
  // Twelve pixels wide, and only the left part is wanted. The rest is bright.
  std::vector<Color> pixels;
  for (int row = 0; row < 8; row++) {
    for (int x = 0; x < 12; x++) {
      const float light = x >= 7 ? 12.5f : row == 0 ? 0.0f : 1.25f;
      pixels.push_back({light, light, light});
    }
  }
  const auto hdr = MakeHdrPicture(device.Get(), 12, 8, pixels);
  Picture picture;
  to_sdr.Convert(hdr.Get(), 7, 5, {200, 1000},
                 [&](const hdr_share::Planes& planes) { picture.Take(planes); });
  Check(picture.width == 7 && picture.height == 5, "An uneven size stays as it is");
  CheckColor("The top row is at the top", picture.At(3, 0), {16, 128, 128}, 1);
  CheckColor("The rest is below it", picture.At(3, 1), {177, 128, 128}, 1);
  CheckColor("Nothing comes in from outside", picture.At(6, 4), {177, 128, 128}, 1);
}

// Real windows

LRESULT CALLBACK OnMessage(HWND window, UINT message, WPARAM first, LPARAM second) {
  if (message != WM_PAINT) return DefWindowProcW(window, message, first, second);
  PAINTSTRUCT paint;
  const HDC dc = BeginPaint(window, &paint);
  RECT area;
  GetClientRect(window, &area);
  const COLORREF colors[] = {RGB(255, 255, 255), RGB(128, 128, 128), RGB(180, 0, 0),
                             RGB(0, 0, 180)};
  for (int i = 0; i < 4; i++) {
    const int x = (i % 2) * area.right / 2;
    const int y = (i / 2) * area.bottom / 2;
    const RECT part = {x, y, x + area.right / 2, y + area.bottom / 2};
    const HBRUSH brush = CreateSolidBrush(colors[i]);
    FillRect(dc, &part, brush);
    DeleteObject(brush);
  }
  EndPaint(window, &paint);
  return 0;
}

HWND MakeWindow(const POINT& corner) {
  static const ATOM kind = [] {
    WNDCLASSW about = {};
    about.lpfnWndProc = OnMessage;
    about.hInstance = GetModuleHandleW(nullptr);
    about.lpszClassName = L"Null9HdrShareTest";
    return RegisterClassW(&about);
  }();
  const HWND window =
      CreateWindowExW(WS_EX_TOPMOST | WS_EX_APPWINDOW, MAKEINTATOM(kind), L"Null9 HDR share test",
                      WS_POPUP, corner.x + 100, corner.y + 100, 400, 300, nullptr, nullptr,
                      GetModuleHandleW(nullptr), nullptr);
  ShowWindow(window, SW_SHOWNOACTIVATE);
  UpdateWindow(window);
  return window;
}

void InvertWindow(HWND window) {
  RECT area;
  GetClientRect(window, &area);
  const HDC dc = GetDC(window);
  InvertRect(dc, &area);
  GdiFlush();
  ReleaseDC(window, dc);
}

void Wait(int milliseconds) {
  const auto end = std::chrono::steady_clock::now() + std::chrono::milliseconds(milliseconds);
  while (std::chrono::steady_clock::now() < end) {
    MSG message;
    while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) DispatchMessageW(&message);
    std::this_thread::sleep_for(std::chrono::milliseconds(5));
  }
}

// Asks as often as a share does, for a second and a half after the first picture.
hdr_share::Answer Capture(hdr_share::HdrShare& share, Picture& picture) {
  auto answer = hdr_share::Answer::kWait;
  bool has_picture = false;
  for (int i = 0; i < 45 || (i < 150 && !has_picture); i++) {
    answer = share.Next([&](const hdr_share::Planes& planes) { picture.Take(planes); });
    if (answer == hdr_share::Answer::kUseOrdinary) return answer;
    has_picture = has_picture || answer == hdr_share::Answer::kNew;
    Wait(33);
  }
  return has_picture ? hdr_share::Answer::kNew : answer;
}

std::string Reason(const hdr_share::HdrShare& share) {
  if (share.failure() == 0) return "";
  char text[32];
  std::snprintf(text, sizeof(text), " (0x%08x)", static_cast<unsigned>(share.failure()));
  return text;
}

void CheckPatches(const std::string& what, const Picture& picture, int left, int top,
                  bool is_hdr) {
  if (picture.width < left + 400 || picture.height < top + 300) {
    Check(false, what + ": the picture is only " + std::to_string(picture.width) + " x " +
                     std::to_string(picture.height));
    return;
  }
  const Yuv white = picture.At(left + 100, top + 75);
  Check(white.y >= (is_hdr ? 215 : 234) && std::abs(white.u - 128) <= 2 &&
            std::abs(white.v - 128) <= 2,
        what + ": white is " + std::to_string(white.y) + " of 235");
  CheckColor(what + ": gray", picture.At(left + 300, top + 75), {126, 128, 128}, 3);
  CheckColor(what + ": red", picture.At(left + 100, top + 225), {62, 101, 207}, 3);
  CheckColor(what + ": blue", picture.At(left + 300, top + 225), {34, 207, 115}, 3);
}

// Draws like an HDR game, half as bright as ordinary white.
void DrawLikeAGame(HWND window, float white) {
  const auto device = MakeDevice(D3D_DRIVER_TYPE_HARDWARE);
  ComPtr<ID3D11DeviceContext> context;
  device->GetImmediateContext(&context);
  ComPtr<IDXGIDevice> dxgi;
  ComPtr<IDXGIAdapter> adapter;
  ComPtr<IDXGIFactory2> factory;
  Need(device.As(&dxgi), "Finding the graphics card");
  Need(dxgi->GetAdapter(&adapter), "Finding the graphics card");
  Need(adapter->GetParent(IID_PPV_ARGS(&factory)), "Finding the graphics card");
  DXGI_SWAP_CHAIN_DESC1 wanted = {};
  wanted.Format = DXGI_FORMAT_R16G16B16A16_FLOAT;
  wanted.SampleDesc.Count = 1;
  wanted.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
  wanted.BufferCount = 2;
  wanted.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
  ComPtr<IDXGISwapChain1> chain;
  Need(factory->CreateSwapChainForHwnd(device.Get(), window, &wanted, nullptr, nullptr, &chain),
       "Drawing like a game");
  ComPtr<IDXGISwapChain3> newer;
  Need(chain.As(&newer), "Drawing like a game");
  Need(newer->SetColorSpace1(DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709), "Drawing like a game");

  const auto share = hdr_share::ForWindow(reinterpret_cast<intptr_t>(window), {false, 80});
  Picture picture;
  bool has_picture = false;
  for (int i = 0; i < 60; i++) {
    ComPtr<ID3D11Texture2D> buffer;
    ComPtr<ID3D11RenderTargetView> view;
    Need(chain->GetBuffer(0, IID_PPV_ARGS(&buffer)), "Drawing like a game");
    Need(device->CreateRenderTargetView(buffer.Get(), nullptr, &view), "Drawing like a game");
    const float light = white / 80 / 2;
    const float color[] = {light, light, light, 1};
    context->ClearRenderTargetView(view.Get(), color);
    Need(chain->Present(1, 0), "Drawing like a game");
    has_picture = share->Next([&](const hdr_share::Planes& planes) { picture.Take(planes); }) ==
                      hdr_share::Answer::kNew ||
                  has_picture;
    Wait(16);
  }
  if (!has_picture) {
    Check(false, "A window that draws like an HDR game gives a picture" + Reason(*share));
    return;
  }
  CheckColor("A window that draws like an HDR game", picture.At(200, 150), {177, 128, 128}, 2);
}

// A computer without a mouse may hide it, and then there is no place.
void CheckMouse(const std::string& what, const hdr_share::HdrShare& share, const RECT& whole) {
  const int width = whole.right - whole.left;
  const int height = whole.bottom - whole.top;
  const auto place_at = [&](int x, int y) {
    SetCursorPos(x, y);
    Wait(50);
    return share.Mouse();
  };
  const auto place = place_at(whole.left + width * 3 / 4, whole.top + height / 4);
  CURSORINFO mouse = {};
  mouse.cbSize = sizeof(mouse);
  GetCursorInfo(&mouse);
  const bool is_shown = mouse.flags == CURSOR_SHOWING;
  Check(place.has_value() == is_shown, what + " knows whether there is a mouse");
  if (!place) return;
  Check(std::abs(place->across - 0.75) < 0.01 && std::abs(place->down - 0.25) < 0.01,
        what + " says where the mouse is");
}

void TestScreen(int number, const hdr_share::Display& display) {
  const std::string name = "Screen " + std::to_string(number);
  const float white = display.is_hdr ? hdr_share::WhiteOf(display.name).value_or(0) : 80;
  std::printf("\n%s: %s, white at %.0f nits, at most %.0f:\n", name.c_str(),
              display.is_hdr ? "HDR" : "no HDR", white, display.peak);
  Check(white > 0, "Windows says how bright white is");
  MONITORINFO about = {};
  about.cbSize = sizeof(about);
  GetMonitorInfoW(display.monitor, &about);
  const HWND window = MakeWindow({about.rcMonitor.left, about.rcMonitor.top});
  Wait(500);
  const auto id = reinterpret_cast<intptr_t>(window);

  const auto as_the_app_does = hdr_share::ForWindow(id, {});
  Picture ignored;
  Check((Capture(*as_the_app_does, ignored) == hdr_share::Answer::kNew) == display.is_hdr,
        "It only steps in on HDR screens");

  Picture of_window;
  auto share = hdr_share::ForWindow(id, {false, 80});
  bool has_picture = Capture(*share, of_window) == hdr_share::Answer::kNew;
  Check(has_picture, "A window gives a picture" + Reason(*share));
  CheckPatches("Window", of_window, 0, 0, display.is_hdr);
  RECT frame;
  GetWindowRect(window, &frame);
  CheckMouse("Window", *share, frame);

  SetWindowPos(window, nullptr, 0, 0, 501, 401, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
  InvalidateRect(window, nullptr, TRUE);
  Wait(200);
  Capture(*share, of_window);
  Check(of_window.width == 501 && of_window.height == 401,
        "The picture grows with the window, to " + std::to_string(of_window.width) + " x " +
            std::to_string(of_window.height));
  SetWindowPos(window, nullptr, 0, 0, 400, 300, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
  InvalidateRect(window, nullptr, TRUE);
  Wait(200);

  Picture of_screen;
  share = hdr_share::ForScreen(number, {false, 80});
  has_picture = Capture(*share, of_screen) == hdr_share::Answer::kNew;
  Check(has_picture, "The screen gives a picture" + Reason(*share));
  CheckPatches("Screen", of_screen, 100, 100, display.is_hdr);
  CheckMouse("Screen", *share, about.rcMonitor);

  share = hdr_share::ForWindow(id, {false, 80});
  Capture(*share, ignored);
  // It can still wake up for pictures that are gone already.
  for (int i = 0; i < 20 && share->WaitForNew(std::chrono::milliseconds(100)); i++) {
    share->Next([&](const hdr_share::Planes& planes) { ignored.Take(planes); });
  }
  auto start = std::chrono::steady_clock::now();
  const bool came = share->WaitForNew(std::chrono::milliseconds(300));
  const auto waited = std::chrono::steady_clock::now() - start;
  Check(!came && waited >= std::chrono::milliseconds(280), "No picture of a still window comes");
  InvertWindow(window);
  start = std::chrono::steady_clock::now();
  const bool is_new =
      share->WaitForNew(std::chrono::seconds(2)) &&
      share->Next([&](const hdr_share::Planes& planes) { ignored.Take(planes); }) ==
          hdr_share::Answer::kNew;
  const std::chrono::duration<double, std::milli> after = std::chrono::steady_clock::now() - start;
  Check(is_new, "A change wakes up whoever waits, after " + std::to_string(after.count()) + " ms");

  DrawLikeAGame(window, white);

  share = hdr_share::ForWindow(id, {false, 80});
  Capture(*share, ignored);
  DestroyWindow(window);
  Wait(200);
  for (int i = 0; i < 40; i++) {
    share->Next([&](const hdr_share::Planes& planes) { ignored.Take(planes); });
    Wait(33);
  }
  Check(true, "Closing the window does no harm");
}

// Only says something about a computer with a graphics card.
void MeasureSpeed() {
  const auto device = MakeDevice(D3D_DRIVER_TYPE_HARDWARE);
  hdr_share::ToSdr to_sdr(device.Get());
  for (const auto& [width, height] : {std::pair(1920, 1080), std::pair(3840, 2160)}) {
    const auto hdr = MakeHdrPicture(
        device.Get(), width, height,
        std::vector<Color>(static_cast<size_t>(width) * height, Color{2.5f, 1, 0.5f}));
    const auto convert = [&] {
      to_sdr.Convert(hdr.Get(), width, height, {200, 1000}, [](const hdr_share::Planes&) {});
    };
    convert();
    const auto start = std::chrono::steady_clock::now();
    for (int i = 0; i < 20; i++) convert();
    const std::chrono::duration<double, std::milli> time = std::chrono::steady_clock::now() - start;
    std::printf("%d x %d takes %.1f ms\n", width, height, time.count() / 20);
  }
}

}  // namespace

int main() {
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  TestColors();
  TestShapes();

  hdr_share::Displays displays;
  displays.Refresh();
  int screens = 0;
  for (int number = 0; number < 64; number++) {
    const auto display = displays.Find(hdr_share::ScreenName(number));
    if (!display) continue;
    screens++;
    TestScreen(number, *display);
  }
  Check(screens > 0, "There is a screen");

  std::printf("\nSpeed:\n");
  MeasureSpeed();
  std::printf("\n%s\n", failures == 0 ? "Everything is right." : "Something is WRONG.");
  return failures == 0 ? 0 : 1;
}
