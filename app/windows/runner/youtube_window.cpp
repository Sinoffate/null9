#include "youtube_window.h"

#include <flutter/standard_method_codec.h>
#include <shlwapi.h>

#pragma warning(push, 0)
#include <WebView2.h>
#include <WebView2EnvironmentOptions.h>
#pragma warning(pop)

#include <atomic>
#include <functional>
#include <utility>

#include "utils.h"

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;

// Has no server. YouTube wants to know which app its player is in.
constexpr wchar_t kOrigin[] = L"https://io.github.sinoffate.null9/";
constexpr const wchar_t* kFrames[] = {L"https://www.youtube.com/",
                                      L"https://www.youtube-nocookie.com/"};

// Implements any of WebView2's handlers with a function.
template <typename Handler, typename First, typename Second>
class Calls final : public Handler {
 public:
  explicit Calls(std::function<void(First, Second)> run)
      : run_(std::move(run)) {}
  STDMETHODIMP QueryInterface(REFIID id, void** to) override {
    if (id != __uuidof(IUnknown) && id != __uuidof(Handler)) {
      *to = nullptr;
      return E_NOINTERFACE;
    }
    *to = this;
    AddRef();
    return S_OK;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return ++count_; }
  STDMETHODIMP_(ULONG) Release() override {
    const ULONG left = --count_;
    if (left == 0) delete this;
    return left;
  }
  STDMETHODIMP Invoke(First first, Second second) override {
    run_(first, second);
    return S_OK;
  }

 private:
  std::function<void(First, Second)> run_;
  std::atomic<ULONG> count_{0};
};

// Holds one of these until a function of WebView2 has taken it.
template <typename Handler>
class Held {
 public:
  explicit Held(Handler* handler) : handler_(handler) { handler_->AddRef(); }
  ~Held() { handler_->Release(); }
  Held(const Held&) = delete;
  Held& operator=(const Held&) = delete;
  operator Handler*() const { return handler_; }

 private:
  Handler* handler_;
};

std::wstring Taken(LPWSTR text) {
  std::wstring copy = text != nullptr ? text : L"";
  ::CoTaskMemFree(text);
  return copy;
}

std::wstring Widened(const std::string& text) {
  const int length = static_cast<int>(text.size());
  std::wstring wide(static_cast<size_t>(::MultiByteToWideChar(
                        CP_UTF8, 0, text.data(), length, nullptr, 0)),
                    L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.data(), length, wide.data(),
                        static_cast<int>(wide.size()));
  return wide;
}

bool Begins(const std::wstring& text, const wchar_t* with) {
  return text.rfind(with, 0) == 0;
}

// Only our page opens, and in it only YouTube's player.
void OnNavigation(ICoreWebView2NavigationStartingEventArgs* about,
                  bool is_frame) {
  LPWSTR text = nullptr;
  about->get_Uri(&text);
  const std::wstring address = Taken(text);
  bool is_known = is_frame ? address == L"about:blank" : address == kOrigin;
  for (const wchar_t* frame : kFrames) {
    is_known = is_known || (is_frame && Begins(address, frame));
  }
  if (!is_known) about->put_Cancel(TRUE);
}

std::wstring Folder() {
  wchar_t temporary[MAX_PATH + 1];
  const DWORD length = ::GetTempPathW(MAX_PATH + 1, temporary);
  return std::wstring(temporary, length) + L"null9-youtube";
}

}  // namespace

YoutubeWindow::YoutubeWindow(flutter::BinaryMessenger* messenger, HWND window,
                             HWND picture)
    : window_(window), picture_(picture) {
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "null9/youtube", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<Result> result) {
        OnCall(call, std::move(result));
      });
}

YoutubeWindow::~YoutubeWindow() {
  channel_->SetMethodCallHandler(nullptr);
  Close();
}

void YoutubeWindow::OnMessage(UINT message) {
  if (controller_ != nullptr && (message == WM_MOVE || message == WM_MOVING)) {
    controller_->NotifyParentWindowPositionChanged();
  }
}

void YoutubeWindow::OnCall(const flutter::MethodCall<EncodableValue>& call,
                           std::unique_ptr<Result> result) {
  const std::string& method = call.method_name();
  if (method == "open") {
    const auto& about = std::get<EncodableMap>(*call.arguments());
    Open(std::get<int32_t>(about.at(EncodableValue("number"))),
         std::get<std::string>(about.at(EncodableValue("page"))),
         std::move(result));
    return;
  }
  if (method == "close") {
    Close();
  } else if (controller_ == nullptr) {
    // It has gone in the meantime.
  } else if (method == "show") {
    const auto& about = std::get<EncodableMap>(*call.arguments());
    const auto number = [&about](const char* name) {
      return std::get<int32_t>(about.at(EncodableValue(name)));
    };
    // The app's picture need not begin at the corner of the window.
    POINT corner = {number("x"), number("y")};
    ::MapWindowPoints(picture_, window_, &corner, 1);
    const int width = number("width");
    const int height = number("height");
    ::SetWindowPos(frame_, HWND_TOP, corner.x, corner.y, width, height,
                   SWP_NOACTIVATE | SWP_SHOWWINDOW);
    controller_->put_Bounds({0, 0, width, height});
    controller_->put_IsVisible(TRUE);
  } else if (method == "hide") {
    if (::IsChild(frame_, ::GetFocus())) ::SetFocus(picture_);
    controller_->put_IsVisible(FALSE);
    ::ShowWindow(frame_, SW_HIDE);
  } else if (method == "say") {
    const auto& command = std::get<std::string>(*call.arguments());
    // Only what an order can hold, so that it never ends the text it stands
    // in.
    if (command.find_first_not_of(
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
            " ._-") == std::string::npos) {
      view_->ExecuteScript((L"command('" + Widened(command) + L"')").c_str(),
                           nullptr);
    }
  } else {
    result->NotImplemented();
    return;
  }
  result->Success();
}

void YoutubeWindow::Open(int number, const std::string& page,
                         std::unique_ptr<Result> result) {
  Close();
  number_ = number;
  page_ = page;
  opening_ = std::move(result);
  frame_ = ::CreateWindowExW(
      0, L"STATIC", L"", WS_CHILD | WS_CLIPSIBLINGS | WS_CLIPCHILDREN, 0, 0, 1,
      1, window_, nullptr, ::GetModuleHandleW(nullptr), nullptr);
  const auto options = Microsoft::WRL::Make<CoreWebView2EnvironmentOptions>();
  if (frame_ == nullptr || options == nullptr) return Answer(false);
  // Otherwise a video starts only after a press inside the page, and the press
  // is beside it, or someone else's.
  options->put_AdditionalBrowserArguments(
      L"--autoplay-policy=no-user-gesture-required");
  const std::weak_ptr<int> life = life_;
  const Held handler(
      new Calls<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler,
                HRESULT, ICoreWebView2Environment*>(
          [this, life](HRESULT problem, ICoreWebView2Environment* made) {
            if (life.expired()) return;
            if (FAILED(problem) || made == nullptr) return Answer(false);
            OnEnvironment(made);
          }));
  if (FAILED(::CreateCoreWebView2EnvironmentWithOptions(
          nullptr, Folder().c_str(), options.Get(), handler))) {
    Answer(false);
  }
}

void YoutubeWindow::OnEnvironment(ICoreWebView2Environment* environment) {
  environment_ = environment;
  environment_->AddRef();
  Microsoft::WRL::ComPtr<ICoreWebView2Environment10> newer;
  Microsoft::WRL::ComPtr<ICoreWebView2ControllerOptions> options;
  if (FAILED(environment_->QueryInterface(IID_PPV_ARGS(&newer))) ||
      FAILED(newer->CreateCoreWebView2ControllerOptions(&options)) ||
      // Cookies and the rest go away with it.
      FAILED(options->put_IsInPrivateModeEnabled(TRUE))) {
    return Answer(false);
  }
  const std::weak_ptr<int> life = life_;
  const Held handler(
      new Calls<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler,
                HRESULT, ICoreWebView2Controller*>(
          [this, life](HRESULT problem, ICoreWebView2Controller* made) {
            if (life.expired()) {
              if (made != nullptr) made->Close();
              return;
            }
            if (FAILED(problem) || made == nullptr) return Answer(false);
            OnController(made);
          }));
  if (FAILED(newer->CreateCoreWebView2ControllerWithOptions(
          frame_, options.Get(), handler))) {
    Answer(false);
  }
}

void YoutubeWindow::OnController(ICoreWebView2Controller* controller) {
  controller_ = controller;
  controller_->AddRef();
  controller_->put_IsVisible(FALSE);
  if (FAILED(controller_->get_CoreWebView2(&view_)) || !Restrict() ||
      FAILED(view_->Navigate(kOrigin))) {
    return Answer(false);
  }
  Answer(true);
}

bool YoutubeWindow::Restrict() {
  Microsoft::WRL::ComPtr<ICoreWebView2Settings> settings;
  if (FAILED(view_->get_Settings(&settings)) ||
      FAILED(settings->put_AreDevToolsEnabled(FALSE)) ||
      FAILED(settings->put_AreHostObjectsAllowed(FALSE)) ||
      FAILED(settings->put_AreDefaultContextMenusEnabled(FALSE)) ||
      FAILED(settings->put_AreDefaultScriptDialogsEnabled(FALSE)) ||
      FAILED(settings->put_IsStatusBarEnabled(FALSE))) {
    return false;
  }
  EventRegistrationToken token;
  const Held on_message(
      new Calls<ICoreWebView2WebMessageReceivedEventHandler, ICoreWebView2*,
                ICoreWebView2WebMessageReceivedEventArgs*>(
          [this](auto*, auto* about) {
            LPWSTR text = nullptr;
            if (FAILED(about->TryGetWebMessageAsString(&text))) return;
            Tell("said", Utf8FromUtf16(Taken(text).c_str()));
          }));
  const Held on_page(
      new Calls<ICoreWebView2NavigationStartingEventHandler, ICoreWebView2*,
                ICoreWebView2NavigationStartingEventArgs*>(
          [](auto*, auto* about) { OnNavigation(about, false); }));
  const Held on_frame(
      new Calls<ICoreWebView2NavigationStartingEventHandler, ICoreWebView2*,
                ICoreWebView2NavigationStartingEventArgs*>(
          [](auto*, auto* about) { OnNavigation(about, true); }));
  const Held on_link(
      new Calls<ICoreWebView2NewWindowRequestedEventHandler, ICoreWebView2*,
                ICoreWebView2NewWindowRequestedEventArgs*>(
          [this](auto*, auto* about) {
            about->put_Handled(TRUE);
            LPWSTR text = nullptr;
            about->get_Uri(&text);
            Tell("link", Utf8FromUtf16(Taken(text).c_str()));
          }));
  const Held on_permission(
      new Calls<ICoreWebView2PermissionRequestedEventHandler, ICoreWebView2*,
                ICoreWebView2PermissionRequestedEventArgs*>(
          [](auto*, auto* about) {
            about->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
          }));
  const Held on_end(
      new Calls<ICoreWebView2ProcessFailedEventHandler, ICoreWebView2*,
                ICoreWebView2ProcessFailedEventArgs*>([this](auto*,
                                                             auto* about) {
        // The others start again by themselves.
        COREWEBVIEW2_PROCESS_FAILED_KIND kind;
        if (SUCCEEDED(about->get_ProcessFailedKind(&kind)) &&
            (kind == COREWEBVIEW2_PROCESS_FAILED_KIND_BROWSER_PROCESS_EXITED ||
             kind == COREWEBVIEW2_PROCESS_FAILED_KIND_RENDER_PROCESS_EXITED ||
             kind ==
                 COREWEBVIEW2_PROCESS_FAILED_KIND_FRAME_RENDER_PROCESS_EXITED)) {
          Tell("gone", "");
        }
      }));
  // The page has an origin of its own without any server.
  const Held on_request(
      new Calls<ICoreWebView2WebResourceRequestedEventHandler, ICoreWebView2*,
                ICoreWebView2WebResourceRequestedEventArgs*>(
          [this](auto*, auto* about) {
            Microsoft::WRL::ComPtr<IStream> stream;
            stream.Attach(::SHCreateMemStream(
                reinterpret_cast<const BYTE*>(page_.data()),
                static_cast<UINT>(page_.size())));
            Microsoft::WRL::ComPtr<ICoreWebView2WebResourceResponse> response;
            if (SUCCEEDED(environment_->CreateWebResourceResponse(
                    stream.Get(), 200, L"OK",
                    L"Content-Type: text/html; charset=utf-8", &response))) {
              about->put_Response(response.Get());
            }
          }));
  Microsoft::WRL::ComPtr<ICoreWebView2_4> newer;
  const Held on_download(
      new Calls<ICoreWebView2DownloadStartingEventHandler, ICoreWebView2*,
                ICoreWebView2DownloadStartingEventArgs*>(
          [](auto*, auto* about) { about->put_Cancel(TRUE); }));
  return SUCCEEDED(view_->QueryInterface(IID_PPV_ARGS(&newer))) &&
         SUCCEEDED(newer->add_DownloadStarting(on_download, &token)) &&
         SUCCEEDED(view_->add_WebMessageReceived(on_message, &token)) &&
         SUCCEEDED(view_->add_NavigationStarting(on_page, &token)) &&
         SUCCEEDED(view_->add_FrameNavigationStarting(on_frame, &token)) &&
         SUCCEEDED(view_->add_NewWindowRequested(on_link, &token)) &&
         SUCCEEDED(view_->add_PermissionRequested(on_permission, &token)) &&
         SUCCEEDED(view_->add_ProcessFailed(on_end, &token)) &&
         SUCCEEDED(view_->AddWebResourceRequestedFilter(
             kOrigin, COREWEBVIEW2_WEB_RESOURCE_CONTEXT_DOCUMENT)) &&
         SUCCEEDED(view_->add_WebResourceRequested(on_request, &token));
}

void YoutubeWindow::Answer(bool is_open) {
  const std::unique_ptr<Result> result = std::move(opening_);
  if (!is_open) Close();
  if (result) result->Success(EncodableValue(is_open));
}

void YoutubeWindow::Tell(const char* method, const std::string& text) {
  channel_->InvokeMethod(
      method, std::make_unique<EncodableValue>(EncodableMap{
                  {EncodableValue("number"), EncodableValue(number_)},
                  {EncodableValue("text"), EncodableValue(text)},
              }));
}

void YoutubeWindow::Close() {
  // Answers that are still on their way find nobody.
  life_ = std::make_shared<int>(0);
  if (frame_ != nullptr && ::IsChild(frame_, ::GetFocus())) {
    ::SetFocus(picture_);
  }
  if (view_ != nullptr) view_->Release();
  view_ = nullptr;
  if (controller_ != nullptr) {
    controller_->Close();
    controller_->Release();
  }
  controller_ = nullptr;
  if (environment_ != nullptr) environment_->Release();
  environment_ = nullptr;
  if (frame_ != nullptr) ::DestroyWindow(frame_);
  frame_ = nullptr;
  if (const std::unique_ptr<Result> result = std::move(opening_)) {
    result->Success(EncodableValue(false));
  }
}
