// Shows what Windows passes on from the buttons of headphones. It is an ordinary program, not
// an installed package, like Null9. See ../README.md.
//
// It asks in three ways at once: the call control of Windows, the player buttons, and the
// telephone buttons of USB headsets. It uses the microphone the way a call does, and throws
// the sound away.

#include <windows.h>
#include <audioclient.h>
#include <mmdeviceapi.h>
#include <systemmediatransportcontrolsinterop.h>

#include <winrt/Windows.ApplicationModel.Calls.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.h>

#include <atomic>
#include <cstdio>
#include <string>
#include <thread>
#include <vector>

namespace calls = winrt::Windows::ApplicationModel::Calls;
namespace media = winrt::Windows::Media;

namespace {

constexpr UINT kLine = WM_APP + 1;
constexpr int kCopy = 1;
constexpr USHORT kTelephony = 0x0B;
constexpr USHORT kConsumer = 0x0C;

HWND window = nullptr;
HWND list = nullptr;
std::atomic<bool> is_on{true};
std::atomic<int> player_presses{0};
bool is_test = false;

/// From any thread.
void Say(const std::wstring& text) {
  SYSTEMTIME now;
  GetLocalTime(&now);
  wchar_t time[32];
  swprintf_s(time, L"%02d:%02d:%02d.%03d ", now.wHour, now.wMinute, now.wSecond,
             now.wMilliseconds);
  auto* line = new std::wstring(time + text + L"\r\n");
  if (is_test) {
    wprintf(L"%ls", line->c_str());
    fflush(stdout);
  }
  if (!PostMessageW(window, kLine, 0, reinterpret_cast<LPARAM>(line))) delete line;
}

std::wstring Code(HRESULT code) {
  wchar_t text[16];
  swprintf_s(text, L"0x%08X", static_cast<unsigned>(code));
  return text;
}

/// Runs one step, and says how it went.
template <typename Step>
bool Try(const wchar_t* name, Step step) {
  try {
    step();
    Say(std::wstring(name) + L": works");
    return true;
  } catch (const winrt::hresult_error& error) {
    Say(std::wstring(name) + L": refused, " + Code(error.code()) + L" " +
        std::wstring(error.message()));
    return false;
  }
}

class CallControl {
 public:
  void Begin() {
    if (!Try(L"call control, get", [&] {
          coordinator_ = calls::VoipCallCoordinator::GetDefault();
          if (!coordinator_) throw winrt::hresult_error(E_POINTER);
        })) {
      return;
    }
    Try(L"call control, listen for mute", [&] {
      coordinator_.MuteStateChanged([](auto&&, const calls::MuteChangeEventArgs& change) {
        Say(change.Muted() ? L"CALL CONTROL: mute" : L"CALL CONTROL: unmute");
      });
    });
    if (!Try(L"call control, new call", [&] {
          call_ = coordinator_.RequestNewOutgoingCall(L"trial", L"Headset trial", L"Null9",
                                                      calls::VoipPhoneCallMedia::Audio);
          if (!call_) throw winrt::hresult_error(E_POINTER);
        })) {
      return;
    }
    Try(L"call control, listen for hang up", [&] {
      call_.EndRequested([](auto&&, auto&&) { Say(L"CALL CONTROL: hang up"); });
      call_.HoldRequested([](auto&&, auto&&) { Say(L"CALL CONTROL: hold"); });
      call_.ResumeRequested([](auto&&, auto&&) { Say(L"CALL CONTROL: go on"); });
    });
    Try(L"call control, call is active", [&] { call_.NotifyCallActive(); });
  }

  /// Windows should echo or accept this, if it keeps a call for the trial at all.
  void Mute() {
    if (!coordinator_) return;
    Try(L"call control, say muted", [&] { coordinator_.NotifyMuted(); });
    Try(L"call control, say unmuted", [&] { coordinator_.NotifyUnmuted(); });
  }

  void End() {
    if (call_) Try(L"call control, end", [&] { call_.NotifyCallEnded(); });
    call_ = nullptr;
    coordinator_ = nullptr;
  }

 private:
  calls::VoipCallCoordinator coordinator_{nullptr};
  calls::VoipPhoneCall call_{nullptr};
};

const wchar_t* Name(media::SystemMediaTransportControlsButton button) {
  using Button = media::SystemMediaTransportControlsButton;
  switch (button) {
    case Button::Play: return L"play";
    case Button::Pause: return L"pause";
    case Button::Stop: return L"stop";
    case Button::Next: return L"next";
    case Button::Previous: return L"previous";
    default: return L"another button";
  }
}

class Player {
 public:
  void Begin() {
    Try(L"player buttons", [&] {
      auto interop = winrt::get_activation_factory<media::SystemMediaTransportControls,
                                                   ISystemMediaTransportControlsInterop>();
      winrt::check_hresult(interop->GetForWindow(
          window, winrt::guid_of<media::SystemMediaTransportControls>(),
          winrt::put_abi(controls_)));
      controls_.IsPlayEnabled(true);
      controls_.IsPauseEnabled(true);
      controls_.IsStopEnabled(true);
      controls_.ButtonPressed(
          [](auto&&, const media::SystemMediaTransportControlsButtonPressedEventArgs& press) {
            player_presses++;
            Say(std::wstring(L"PLAYER: ") + Name(press.Button()));
          });
      controls_.PlaybackStatus(media::MediaPlaybackStatus::Playing);
      controls_.DisplayUpdater().Type(media::MediaPlaybackType::Music);
      controls_.DisplayUpdater().MusicProperties().Title(L"Headset trial");
      controls_.DisplayUpdater().Update();
    });
  }

  void End() {
    if (controls_) controls_.IsEnabled(false);
    controls_ = nullptr;
  }

 private:
  media::SystemMediaTransportControls controls_{nullptr};
};

/// The usages of a USB headset that mean something here. Anything else is only counted.
void ListenToUsb() {
  RAWINPUTDEVICE wanted[] = {
      {kTelephony, 0, RIDEV_PAGEONLY | RIDEV_INPUTSINK, window},
      {kConsumer, 1, RIDEV_INPUTSINK, window},
  };
  if (RegisterRawInputDevices(wanted, ARRAYSIZE(wanted), sizeof(RAWINPUTDEVICE))) {
    Say(L"USB telephone buttons: works");
  } else {
    Say(L"USB telephone buttons: refused, " + Code(HRESULT_FROM_WIN32(GetLastError())));
  }
  UINT count = 0;
  GetRawInputDeviceList(nullptr, &count, sizeof(RAWINPUTDEVICELIST));
  std::vector<RAWINPUTDEVICELIST> all(count);
  count = GetRawInputDeviceList(all.data(), &count, sizeof(RAWINPUTDEVICELIST));
  if (count == static_cast<UINT>(-1)) return;
  for (UINT i = 0; i < count; i++) {
    RID_DEVICE_INFO info{};
    UINT size = info.cbSize = sizeof(info);
    if (all[i].dwType != RIM_TYPEHID ||
        GetRawInputDeviceInfoW(all[i].hDevice, RIDI_DEVICEINFO, &info, &size) ==
            static_cast<UINT>(-1) ||
        info.hid.usUsagePage != kTelephony) {
      continue;
    }
    Say(L"a device with telephone buttons, kind " + std::to_wstring(info.hid.usUsage) +
        L", maker " + Code(info.hid.dwVendorId) + L", product " + Code(info.hid.dwProductId));
  }
}

void OnUsb(HRAWINPUT handle) {
  UINT size = 0;
  GetRawInputData(handle, RID_INPUT, nullptr, &size, sizeof(RAWINPUTHEADER));
  std::vector<BYTE> data(size);
  if (size < sizeof(RAWINPUTHEADER) ||
      GetRawInputData(handle, RID_INPUT, data.data(), &size, sizeof(RAWINPUTHEADER)) != size) {
    return;
  }
  const auto& input = *reinterpret_cast<const RAWINPUT*>(data.data());
  if (input.header.dwType != RIM_TYPEHID) return;
  RID_DEVICE_INFO info{};
  UINT info_size = info.cbSize = sizeof(info);
  if (GetRawInputDeviceInfoW(input.header.hDevice, RIDI_DEVICEINFO, &info, &info_size) ==
      static_cast<UINT>(-1)) {
    return;
  }
  std::wstring text = info.hid.usUsagePage == kTelephony ? L"USB TELEPHONE:" : L"USB PLAYER:";
  const size_t length = size_t{input.data.hid.dwSizeHid} * input.data.hid.dwCount;
  const BYTE* bytes = input.data.hid.bRawData;
  const size_t room = data.data() + data.size() - bytes;
  for (size_t i = 0; i < length && i < room && i < 32; i++) {
    wchar_t byte[8];
    swprintf_s(byte, L" %02X", bytes[i]);
    text += byte;
  }
  Say(text);
}

/// Opens the microphone and the speakers as a call does. That is what makes Bluetooth
/// headphones change from music to calls.
class Sound {
 public:
  void Begin() {
    record_ = std::thread([] { Run(eCapture); });
    play_ = std::thread([] { Run(eRender); });
  }

  void End() {
    is_on = false;
    if (record_.joinable()) record_.join();
    if (play_.joinable()) play_.join();
  }

 private:
  static void Run(EDataFlow flow) {
    winrt::init_apartment();
    const wchar_t* name = flow == eCapture ? L"microphone" : L"speakers";
    Try(name, [&] {
      auto devices = winrt::create_instance<IMMDeviceEnumerator>(__uuidof(MMDeviceEnumerator));
      winrt::com_ptr<IMMDevice> device;
      winrt::check_hresult(
          devices->GetDefaultAudioEndpoint(flow, eCommunications, device.put()));
      winrt::com_ptr<IAudioClient2> client;
      winrt::check_hresult(device->Activate(__uuidof(IAudioClient2), CLSCTX_ALL, nullptr,
                                            client.put_void()));
      AudioClientProperties properties{};
      properties.cbSize = sizeof(properties);
      properties.eCategory = AudioCategory_Communications;
      winrt::check_hresult(client->SetClientProperties(&properties));
      WAVEFORMATEX* format = nullptr;
      winrt::check_hresult(client->GetMixFormat(&format));
      const HRESULT begun = client->Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 10'000'000, 0,
                                               format, nullptr);
      CoTaskMemFree(format);
      winrt::check_hresult(begun);
      winrt::com_ptr<IAudioCaptureClient> capture;
      winrt::com_ptr<IAudioRenderClient> render;
      UINT32 room = 0;
      winrt::check_hresult(client->GetBufferSize(&room));
      if (flow == eCapture) {
        winrt::check_hresult(
            client->GetService(__uuidof(IAudioCaptureClient), capture.put_void()));
      } else {
        winrt::check_hresult(client->GetService(__uuidof(IAudioRenderClient), render.put_void()));
      }
      winrt::check_hresult(client->Start());
      Say(std::wstring(name) + L": in use");
      while (is_on) {
        BYTE* data = nullptr;
        UINT32 frames = 0;
        if (capture) {
          DWORD flags = 0;
          while (capture->GetBuffer(&data, &frames, &flags, nullptr, nullptr) == S_OK) {
            // Never looked at.
            winrt::check_hresult(capture->ReleaseBuffer(frames));
          }
        } else {
          winrt::check_hresult(client->GetCurrentPadding(&frames));
          if (room > frames) {
            winrt::check_hresult(render->GetBuffer(room - frames, &data));
            winrt::check_hresult(
                render->ReleaseBuffer(room - frames, AUDCLNT_BUFFERFLAGS_SILENT));
          }
        }
        Sleep(50);
      }
      client->Stop();
    });
  }

  std::thread record_;
  std::thread play_;
};

void Copy() {
  const int length = GetWindowTextLengthW(list) + 1;
  HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, length * sizeof(wchar_t));
  if (!memory) return;
  GetWindowTextW(list, static_cast<wchar_t*>(GlobalLock(memory)), length);
  GlobalUnlock(memory);
  if (!OpenClipboard(window)) {
    GlobalFree(memory);
    return;
  }
  EmptyClipboard();
  if (!SetClipboardData(CF_UNICODETEXT, memory)) GlobalFree(memory);
  CloseClipboard();
}

LRESULT CALLBACK OnMessage(HWND handle, UINT message, WPARAM first, LPARAM second) {
  switch (message) {
    case kLine: {
      auto* line = reinterpret_cast<std::wstring*>(second);
      const int end = GetWindowTextLengthW(list);
      SendMessageW(list, EM_SETSEL, end, end);
      SendMessageW(list, EM_REPLACESEL, FALSE, reinterpret_cast<LPARAM>(line->c_str()));
      delete line;
      return 0;
    }
    case WM_INPUT:
      OnUsb(reinterpret_cast<HRAWINPUT>(second));
      break;
    case WM_SIZE:
      MoveWindow(list, 0, 40, LOWORD(second), HIWORD(second) - 40, TRUE);
      return 0;
    case WM_COMMAND:
      if (LOWORD(first) == kCopy) Copy();
      return 0;
    case WM_DESTROY:
      PostQuitMessage(0);
      return 0;
  }
  return DefWindowProcW(handle, message, first, second);
}

/// Presses keys together, for a machine without headphones.
void PressKeys(const wchar_t* name, std::vector<WORD> keys) {
  std::vector<INPUT> all;
  auto add = [&](WORD key, DWORD flags) {
    INPUT input{};
    input.type = INPUT_KEYBOARD;
    input.ki.wVk = key;
    input.ki.dwFlags = flags;
    all.push_back(input);
  };
  for (WORD key : keys) add(key, 0);
  for (auto key = keys.rbegin(); key != keys.rend(); ++key) add(*key, KEYEVENTF_KEYUP);
  const UINT count = static_cast<UINT>(all.size());
  const bool works = SendInput(count, all.data(), sizeof(INPUT)) == count;
  Say(std::wstring(works ? L"test: pressed " : L"test: could not press ") + name);
}

}  // namespace

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, PWSTR arguments, int) {
  is_test = wcscmp(arguments, L"--test") == 0;
  winrt::init_apartment(winrt::apartment_type::single_threaded);
  WNDCLASSW kind{};
  kind.lpfnWndProc = OnMessage;
  kind.hInstance = instance;
  kind.lpszClassName = L"Null9HeadsetTrial";
  kind.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  kind.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
  RegisterClassW(&kind);
  window = CreateWindowW(kind.lpszClassName, L"Headset trial", WS_OVERLAPPEDWINDOW,
                         CW_USEDEFAULT, CW_USEDEFAULT, 900, 600, nullptr, nullptr, instance,
                         nullptr);
  list = CreateWindowW(L"EDIT", L"",
                       WS_CHILD | WS_VISIBLE | WS_VSCROLL | ES_MULTILINE | ES_READONLY |
                           ES_AUTOVSCROLL,
                       0, 40, 880, 520, window, nullptr, instance, nullptr);
  SendMessageW(list, EM_SETLIMITTEXT, 0, 0);
  CreateWindowW(L"BUTTON", L"Copy the list", WS_CHILD | WS_VISIBLE, 8, 6, 140, 28, window,
                reinterpret_cast<HMENU>(static_cast<INT_PTR>(kCopy)), instance, nullptr);
  ShowWindow(window, SW_SHOW);

  Sound sound;
  sound.Begin();
  CallControl control;
  control.Begin();
  Player player;
  player.Begin();
  ListenToUsb();
  Say(L"Press each button of the headphones, short and long. Then try it while another window "
      L"is in front.");

  std::thread test;
  if (is_test) {
    test = std::thread([] {
      Sleep(5000);
      PressKeys(L"play", {VK_MEDIA_PLAY_PAUSE});
      Sleep(2000);
      // Windows 11 mutes the call that it knows of with these.
      for (int i = 0; i < 3; i++) {
        PressKeys(L"Windows, Alt and K", {VK_LWIN, VK_MENU, 'K'});
        Sleep(2000);
      }
      PostMessageW(window, WM_CLOSE, 0, 0);
    });
    control.Mute();
  }
  MSG message;
  while (GetMessageW(&message, nullptr, 0, 0) > 0) {
    TranslateMessage(&message);
    DispatchMessageW(&message);
  }
  if (test.joinable()) test.join();
  player.End();
  control.End();
  sound.End();
  // Only what Null9 could fall back to has to work here.
  return is_test && player_presses == 0 ? 1 : 0;
}
