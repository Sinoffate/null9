// Shows YouTube's own player in a window of its own, with WebView2. See README.md.
//   youtube-trial.exe [--fake] [--quit]
#include <windows.h>
#include <objbase.h>
#include <shlwapi.h>
#include <shlobj.h>

#include <WebView2.h>
#include <WebView2EnvironmentOptions.h>

#include <atomic>
#include <functional>
#include <string>

static const wchar_t kOrigin[] = L"https://io.github.sinoffate.null9/";
static const wchar_t* const kFrames[] = {L"https://www.youtube.com/", L"https://www.youtube-nocookie.com/"};
static HWND window, list;
static ICoreWebView2Environment* environment;
static ICoreWebView2Controller* controller;
static ICoreWebView2* view;
static std::wstring page, fake;
static bool quits, failed;
static HANDLE logFile = INVALID_HANDLE_VALUE;

static void Log(const std::wstring& text) {
  const std::wstring line = text + L"\r\n";
  const int end = GetWindowTextLengthW(list);
  SendMessageW(list, EM_SETSEL, end, end);
  SendMessageW(list, EM_REPLACESEL, FALSE, reinterpret_cast<LPARAM>(line.c_str()));
  char utf8[8192];
  const int size = WideCharToMultiByte(CP_UTF8, 0, line.c_str(), static_cast<int>(line.size()), utf8, sizeof utf8, nullptr, nullptr);
  DWORD written;
  WriteFile(logFile, utf8, static_cast<DWORD>(size), &written, nullptr);
}

static void Finish() {
  if (quits) PostMessageW(window, WM_CLOSE, 0, 0);
}

static bool Check(HRESULT result, const wchar_t* what) {
  if (SUCCEEDED(result)) return true;
  wchar_t code[16];
  swprintf(code, 16, L"%08lX", static_cast<unsigned long>(result));
  Log(std::wstring(L"FAIL ") + what + L": " + code);
  failed = true;
  Finish();
  return false;
}

// Implements any of WebView2's handlers with a function.
template <typename Handler, typename First, typename Second>
class Calls final : public Handler {
 public:
  explicit Calls(std::function<void(First, Second)> run) : run_(std::move(run)) {}
  STDMETHODIMP QueryInterface(REFIID id, void** to) override {
    if (id != __uuidof(IUnknown) && id != __uuidof(Handler)) return *to = nullptr, E_NOINTERFACE;
    *to = this;
    AddRef();
    return S_OK;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return ++count_; }
  STDMETHODIMP_(ULONG) Release() override {
    const ULONG left = --count_;
    if (!left) delete this;
    return left;
  }
  STDMETHODIMP Invoke(First first, Second second) override { return run_(first, second), S_OK; }

 private:
  std::function<void(First, Second)> run_;
  std::atomic<ULONG> count_{0};
};

static std::wstring Resource(int id) {
  HRSRC found = FindResourceW(nullptr, MAKEINTRESOURCEW(id), MAKEINTRESOURCEW(10));
  const char* bytes = static_cast<const char*>(LockResource(LoadResource(nullptr, found)));
  const int size = static_cast<int>(SizeofResource(nullptr, found));
  std::wstring text(static_cast<size_t>(MultiByteToWideChar(CP_UTF8, 0, bytes, size, nullptr, 0)), 0);
  MultiByteToWideChar(CP_UTF8, 0, bytes, size, text.data(), static_cast<int>(text.size()));
  return text;
}

static std::wstring Taken(LPWSTR text) {
  std::wstring copy = text ? text : L"";
  CoTaskMemFree(text);
  return copy;
}

static void Resize() {
  RECT all;
  GetClientRect(window, &all);
  const int below = 230;
  if (controller) controller->put_Bounds({0, 0, all.right, all.bottom - below});
  for (int i = 0; i < 4; i++) MoveWindow(GetDlgItem(window, 100 + i), 8 + i * 138, all.bottom - below + 8, 130, 30, TRUE);
  MoveWindow(list, 0, all.bottom - below + 46, all.right, below - 46, TRUE);
}

// `isFrame` is true for the player inside our page.
static void OnNavigation(ICoreWebView2NavigationStartingEventArgs* args, bool isFrame) {
  LPWSTR text = nullptr;
  args->get_Uri(&text);
  const std::wstring uri = Taken(text);
  bool isKnown = !isFrame && uri == kOrigin;
  for (const wchar_t* frame : kFrames) isKnown |= isFrame && uri.rfind(frame, 0) == 0;
  isKnown |= isFrame && uri == L"about:blank";
  Log((isKnown ? L"opens: " : L"refused to open: ") + uri);
  if (!isKnown) args->put_Cancel(TRUE);
}

static void OnView(ICoreWebView2Controller* made) {
  controller = made;
  controller->AddRef();
  if (!Check(controller->get_CoreWebView2(&view), L"no view")) return;
  ICoreWebView2Settings* settings;
  view->get_Settings(&settings);
  settings->put_AreDevToolsEnabled(FALSE);
  settings->put_AreHostObjectsAllowed(FALSE);
  settings->put_AreDefaultContextMenusEnabled(FALSE);
  settings->put_IsStatusBarEnabled(FALSE);
  settings->Release();

  EventRegistrationToken token;
  view->add_WebMessageReceived(
      new Calls<ICoreWebView2WebMessageReceivedEventHandler, ICoreWebView2*, ICoreWebView2WebMessageReceivedEventArgs*>(
          [](auto*, auto* args) {
            LPWSTR text = nullptr;
            if (FAILED(args->TryGetWebMessageAsString(&text))) return Log(L"dropped a message that is no text");
            const std::wstring line = Taken(text);
            Log(line);
            failed |= line.find(L"FAIL") != line.npos;
            for (const wchar_t* last : {L"test done", L"ended early", L"could not load"})
              if (line.find(last) != line.npos) Finish();
          }),
      &token);
  view->add_NavigationStarting(
      new Calls<ICoreWebView2NavigationStartingEventHandler, ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs*>(
          [](auto*, auto* args) { OnNavigation(args, false); }),
      &token);
  view->add_FrameNavigationStarting(
      new Calls<ICoreWebView2NavigationStartingEventHandler, ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs*>(
          [](auto*, auto* args) { OnNavigation(args, true); }),
      &token);
  view->add_NewWindowRequested(
      new Calls<ICoreWebView2NewWindowRequestedEventHandler, ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs*>(
          [](auto*, auto* args) {
            LPWSTR uri = nullptr;
            args->get_Uri(&uri);
            Log(L"would open in the browser: " + Taken(uri));
            args->put_Handled(TRUE);
          }),
      &token);
  view->add_PermissionRequested(
      new Calls<ICoreWebView2PermissionRequestedEventHandler, ICoreWebView2*, ICoreWebView2PermissionRequestedEventArgs*>(
          [](auto*, auto* args) {
            COREWEBVIEW2_PERMISSION_KIND kind;
            args->get_PermissionKind(&kind);
            Log(L"denied: permission " + std::to_wstring(kind));
            args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
          }),
      &token);
  view->add_ProcessFailed(
      new Calls<ICoreWebView2ProcessFailedEventHandler, ICoreWebView2*, ICoreWebView2ProcessFailedEventArgs*>(
          [](auto*, auto*) { Check(E_FAIL, L"the page's program ended"); }),
      &token);

  // The page has an origin of its own without any server, so YouTube gets the app's id.
  view->AddWebResourceRequestedFilter(kOrigin, COREWEBVIEW2_WEB_RESOURCE_CONTEXT_DOCUMENT);
  view->add_WebResourceRequested(
      new Calls<ICoreWebView2WebResourceRequestedEventHandler, ICoreWebView2*, ICoreWebView2WebResourceRequestedEventArgs*>(
          [](auto*, auto* args) {
            const int size = WideCharToMultiByte(CP_UTF8, 0, page.c_str(), static_cast<int>(page.size()), nullptr, 0, nullptr, nullptr);
            std::string bytes(static_cast<size_t>(size), 0);
            WideCharToMultiByte(CP_UTF8, 0, page.c_str(), static_cast<int>(page.size()), bytes.data(), size, nullptr, nullptr);
            IStream* stream = SHCreateMemStream(reinterpret_cast<const BYTE*>(bytes.data()), static_cast<UINT>(size));
            ICoreWebView2WebResourceResponse* response = nullptr;
            if (Check(environment->CreateWebResourceResponse(stream, 200, L"OK", L"Content-Type: text/html; charset=utf-8", &response),
                      L"no answer for the page")) {
              args->put_Response(response);
              response->Release();
            }
            stream->Release();
          }),
      &token);
  Resize();
  if (fake.empty()) {
    view->Navigate(kOrigin);
  } else {
    view->AddScriptToExecuteOnDocumentCreated(
        fake.c_str(), new Calls<ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandler, HRESULT, LPCWSTR>(
                          [](HRESULT, LPCWSTR) { view->Navigate(kOrigin); }));
  }
}

static void OnEnvironment(ICoreWebView2Environment* made) {
  environment = made;
  environment->AddRef();
  LPWSTR version = nullptr;
  environment->get_BrowserVersionString(&version);
  Log(L"WebView2 " + Taken(version));
  ICoreWebView2Environment10* newer = nullptr;
  if (!Check(environment->QueryInterface(IID_PPV_ARGS(&newer)), L"this WebView2 is too old")) return;
  ICoreWebView2ControllerOptions* options = nullptr;
  newer->CreateCoreWebView2ControllerOptions(&options);
  // Cookies and the rest go away with the window.
  options->put_IsInPrivateModeEnabled(TRUE);
  Check(newer->CreateCoreWebView2ControllerWithOptions(
            window, options,
            new Calls<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler, HRESULT, ICoreWebView2Controller*>(
                [](HRESULT result, ICoreWebView2Controller* made) {
                  if (Check(result, L"could not make the view")) OnView(made);
                })),
        L"could not ask for the view");
  options->Release();
  newer->Release();
}

static LRESULT CALLBACK OnWindow(HWND self, UINT message, WPARAM what, LPARAM more) {
  static const wchar_t* const commands[] = {L"play", L"pause", L"skip", L"test"};
  switch (message) {
    case WM_SIZE:
      Resize();
      return 0;
    case WM_COMMAND:
      if (view && LOWORD(what) >= 100 && LOWORD(what) < 104)
        view->ExecuteScript((std::wstring(L"command('") + commands[LOWORD(what) - 100] + L"')").c_str(), nullptr);
      return 0;
    case WM_TIMER:
      Check(E_ABORT, L"took too long");
      return 0;
    case WM_DESTROY:
      if (controller) controller->Close();
      PostQuitMessage(0);
      return 0;
  }
  return DefWindowProcW(self, message, what, more);
}

int WINAPI wWinMain(HINSTANCE self, HINSTANCE, PWSTR arguments, int) {
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) return 2;
  quits = wcsstr(arguments, L"--quit") != nullptr;
  page = Resource(1);
  if (wcsstr(arguments, L"--fake")) fake = Resource(2);
  logFile = CreateFileW(L"youtube-trial.txt", GENERIC_WRITE, FILE_SHARE_READ, nullptr, CREATE_ALWAYS, 0, nullptr);

  WNDCLASSW kind{};
  kind.lpfnWndProc = OnWindow;
  kind.hInstance = self;
  kind.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  kind.hbrBackground = GetSysColorBrush(COLOR_BTNFACE);
  kind.lpszClassName = L"Null9YouTubeTrial";
  RegisterClassW(&kind);
  window = CreateWindowExW(0, kind.lpszClassName, L"Null9 YouTube trial", WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN, CW_USEDEFAULT,
                           CW_USEDEFAULT, 1000, 860, nullptr, nullptr, self, nullptr);
  static const wchar_t* const labels[] = {L"Play", L"Pause", L"Skip 30 seconds", L"Test again"};
  for (int i = 0; i < 4; i++)
    CreateWindowExW(0, L"BUTTON", labels[i], WS_CHILD | WS_VISIBLE | WS_TABSTOP, 0, 0, 0, 0, window,
                    reinterpret_cast<HMENU>(static_cast<INT_PTR>(100 + i)), self, nullptr);
  list = CreateWindowExW(0, L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_VSCROLL | ES_MULTILINE | ES_READONLY, 0, 0, 0, 0, window,
                         nullptr, self, nullptr);
  Resize();
  ShowWindow(window, SW_SHOW);

  wchar_t temporary[MAX_PATH];
  GetTempPathW(MAX_PATH, temporary);
  const std::wstring folder = std::wstring(temporary) + L"null9-youtube-trial";
  // Without this, a video starts only after a press inside the page. In the app, the press is
  // beside it, or someone else's.
  const auto options = Microsoft::WRL::Make<CoreWebView2EnvironmentOptions>();
  options->put_AdditionalBrowserArguments(L"--autoplay-policy=no-user-gesture-required");
  Check(CreateCoreWebView2EnvironmentWithOptions(
            nullptr, folder.c_str(), options.Get(),
            new Calls<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler, HRESULT, ICoreWebView2Environment*>(
                [](HRESULT result, ICoreWebView2Environment* made) {
                  if (Check(result, L"WebView2 is not on this computer")) OnEnvironment(made);
                })),
        L"WebView2 is not on this computer");
  if (quits) SetTimer(window, 1, 120000, nullptr);
  MSG message;
  while (GetMessageW(&message, nullptr, 0, 0) > 0) {
    TranslateMessage(&message);
    DispatchMessageW(&message);
  }
  return failed;
}
