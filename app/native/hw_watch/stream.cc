#include <windows.h>

#include "stream.h"

#include <sddl.h>
#include <userenv.h>

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <utility>
#include <vector>

#include "failure.h"
#include "shared.h"

namespace hw_watch {

namespace {

// A driver needs some time to load, some of it for the first picture. After this, the
// processor takes over.
constexpr DWORD kStartPatience = 3000;
constexpr DWORD kFramePatience = 1000;

class Handle {
 public:
  Handle() = default;
  explicit Handle(HANDLE handle) : handle_(handle) {}
  Handle(Handle&& other) noexcept : handle_(std::exchange(other.handle_, nullptr)) {}
  Handle& operator=(Handle&& other) noexcept {
    std::swap(handle_, other.handle_);
    return *this;
  }
  ~Handle() {
    if (handle_) CloseHandle(handle_);
  }
  HANDLE get() const { return handle_; }

 private:
  HANDLE handle_ = nullptr;
};

void Must(bool is_right, const char* where) {
  if (is_right) return;
  const DWORD error = GetLastError();
  throw Failure{error ? HRESULT_FROM_WIN32(error) : E_FAIL, where};
}

// The name under which Windows locks the program in. It has no permissions at all, not even
// for the network.
class Container {
 public:
  Container() {
    constexpr wchar_t kName[] = L"Null9.Decode";
    HRESULT made = CreateAppContainerProfile(kName, L"Null9 video decoder",
                                             L"Decodes streams on the graphics card", nullptr, 0,
                                             &sid_);
    if (made == HRESULT_FROM_WIN32(ERROR_ALREADY_EXISTS)) {
      made = DeriveAppContainerSidFromAppContainerName(kName, &sid_);
    }
    Check(made, "making the container");
  }
  ~Container() {
    if (sid_) FreeSid(sid_);
  }
  Container(const Container&) = delete;
  Container& operator=(const Container&) = delete;
  PSID sid() const { return sid_; }

 private:
  PSID sid_ = nullptr;
};

// The rules under which a program starts.
class Rules {
 public:
  explicit Rules(DWORD count) {
    SIZE_T size = 0;
    InitializeProcThreadAttributeList(nullptr, count, 0, &size);
    space_.resize(size);
    Must(InitializeProcThreadAttributeList(list(), count, 0, &size), "making the rules");
  }
  ~Rules() { DeleteProcThreadAttributeList(list()); }
  Rules(const Rules&) = delete;
  Rules& operator=(const Rules&) = delete;

  // `value` has to stay until the program has started.
  template <typename Value>
  void Add(DWORD_PTR rule, Value* value, size_t size = sizeof(Value)) {
    Must(UpdateProcThreadAttribute(list(), 0, rule, value, size, nullptr, nullptr),
         "adding a rule");
  }
  LPPROC_THREAD_ATTRIBUTE_LIST list() {
    return reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(space_.data());
  }

 private:
  std::vector<uint8_t> space_;
};

// Ends the program when it is closed, which Windows also does if the app crashes.
Handle MakeJob() {
  Handle job(CreateJobObjectW(nullptr, nullptr));
  Must(job.get(), "CreateJobObject");
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {};
  limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE |
                                            JOB_OBJECT_LIMIT_ACTIVE_PROCESS |
                                            JOB_OBJECT_LIMIT_DIE_ON_UNHANDLED_EXCEPTION;
  limits.BasicLimitInformation.ActiveProcessLimit = 1;
  Must(SetInformationJobObject(job.get(), JobObjectExtendedLimitInformation, &limits,
                               sizeof(limits)),
       "limits of the job");
  JOBOBJECT_BASIC_UI_RESTRICTIONS screen = {};
  screen.UIRestrictionsClass = JOB_OBJECT_UILIMIT_DESKTOP | JOB_OBJECT_UILIMIT_DISPLAYSETTINGS |
                               JOB_OBJECT_UILIMIT_EXITWINDOWS | JOB_OBJECT_UILIMIT_HANDLES |
                               JOB_OBJECT_UILIMIT_READCLIPBOARD |
                               JOB_OBJECT_UILIMIT_SYSTEMPARAMETERS |
                               JOB_OBJECT_UILIMIT_WRITECLIPBOARD;
  Must(SetInformationJobObject(job.get(), JobObjectBasicUIRestrictions, &screen,
                               sizeof(screen)),
       "limits of the job");
  return job;
}

// A copy for the program, which can do with it only what `access` says.
Handle ForProgram(const Handle& handle, DWORD access) {
  HANDLE copy = nullptr;
  Must(DuplicateHandle(GetCurrentProcess(), handle.get(), GetCurrentProcess(), &copy, access,
                       TRUE, 0),
       "DuplicateHandle");
  return Handle(copy);
}

// The app's own environment can hold private things. Drivers only need to find Windows. And
// Windows needs LOCALAPPDATA, to replace it with a folder for this program alone.
std::wstring Environment() {
  std::wstring result;
  // In the order of the alphabet, as Windows wants it.
  for (const wchar_t* name :
       {L"LOCALAPPDATA", L"ProgramData", L"SystemDrive", L"SystemRoot", L"windir"}) {
    wchar_t value[MAX_PATH];
    const DWORD length = GetEnvironmentVariableW(name, value, MAX_PATH);
    if (length == 0 || length >= MAX_PATH) continue;
    result += std::wstring(name) + L"=" + value;
    result += L'\0';
  }
  result += L'\0';
  return result;
}

std::wstring SystemFolder() {
  wchar_t path[MAX_PATH];
  const UINT length = GetSystemDirectoryW(path, MAX_PATH);
  Must(length > 0 && length < MAX_PATH, "GetSystemDirectory");
  return path;
}

class StreamImpl : public Stream {
 public:
  StreamImpl(const std::wstring& path, const std::wstring& mode) {
    memory_ = Handle(CreateFileMappingW(INVALID_HANDLE_VALUE, nullptr, PAGE_READWRITE, 0,
                                        sizeof(Shared), nullptr));
    Must(memory_.get(), "CreateFileMapping");
    shared_ = static_cast<Shared*>(
        MapViewOfFile(memory_.get(), FILE_MAP_READ | FILE_MAP_WRITE, 0, 0, sizeof(Shared)));
    Must(shared_, "MapViewOfFile");
    try {
      wake_program_ = Handle(CreateEventW(nullptr, FALSE, FALSE, nullptr));
      wake_app_ = Handle(CreateEventW(nullptr, FALSE, FALSE, nullptr));
      Must(wake_program_.get() && wake_app_.get(), "CreateEvent");
      Launch(path, mode);
    } catch (...) {
      Close();
      throw;
    }
  }

  ~StreamImpl() override { Close(); }

  // Whether the program found a graphics card that decodes.
  bool IsReady() { return Wait(kStartPatience) == Reply::kDone; }

  Answer Decode(const uint8_t* data, size_t size, View* view) override {
    if (last_ == Answer::kUnfit || last_ == Answer::kFailed) return last_;
    if (size > kLargestFrame) return Finish(Answer::kUnfit);
    std::memcpy(shared_->frame, data, size);
    shared_->frame_size = static_cast<uint32_t>(size);
    if (!SetEvent(wake_program_.get())) return Finish(Answer::kFailed);
    switch (Wait(has_shown_ ? kFramePatience : kStartPatience)) {
      case Reply::kDone:
        break;
      case Reply::kNeedsKeyFrame:
        return last_ = Answer::kNeedsKeyFrame;
      case Reply::kUnfit:
        return Finish(Answer::kUnfit);
      case Reply::kFailed:
        return Finish(Answer::kFailed);
      default:
        failure_ = "a wrong answer";
        return Finish(Answer::kFailed);
    }
    // Read once, because the program could change them after the check.
    const int width = *static_cast<volatile int32_t*>(&shared_->width);
    const int height = *static_cast<volatile int32_t*>(&shared_->height);
    if (width < 1 || width > kLargestWidth || height < 1 || height > kLargestHeight) {
      failure_ = "a wrong size";
      return Finish(Answer::kFailed);
    }
    has_shown_ = true;
    view->width = width;
    view->height = height;
    view->stride = RowBytes(width);
    view->y = shared_->picture;
    view->uv = shared_->picture + static_cast<size_t>(view->stride) * height;
    return last_ = Answer::kDone;
  }

  const std::string& failure() const override { return failure_; }
  uint32_t program() const override { return GetProcessId(process_.get()); }

 private:
  void Launch(const std::wstring& path, const std::wstring& mode) {
    const Container container;
    job_ = MakeJob();
    const Handle memory = ForProgram(memory_, FILE_MAP_READ | FILE_MAP_WRITE);
    const Handle wait = ForProgram(wake_program_, SYNCHRONIZE);
    const Handle wake = ForProgram(wake_app_, EVENT_MODIFY_STATE);

    SECURITY_CAPABILITIES no_permissions = {};
    no_permissions.AppContainerSid = container.sid();
    HANDLE handles[] = {memory.get(), wait.get(), wake.get()};
    HANDLE job = job_.get();
    DWORD no_programs = PROCESS_CREATION_CHILD_PROCESS_RESTRICTED;
    // Libraries come from Windows only, and no other program can put one in.
    DWORD64 protections =
        PROCESS_CREATION_MITIGATION_POLICY_EXTENSION_POINT_DISABLE_ALWAYS_ON |
        PROCESS_CREATION_MITIGATION_POLICY_STRICT_HANDLE_CHECKS_ALWAYS_ON |
        PROCESS_CREATION_MITIGATION_POLICY_IMAGE_LOAD_NO_REMOTE_ALWAYS_ON |
        PROCESS_CREATION_MITIGATION_POLICY_IMAGE_LOAD_NO_LOW_LABEL_ALWAYS_ON |
        PROCESS_CREATION_MITIGATION_POLICY_IMAGE_LOAD_PREFER_SYSTEM32_ALWAYS_ON |
        PROCESS_CREATION_MITIGATION_POLICY_FONT_DISABLE_ALWAYS_ON;
    Rules rules(5);
    rules.Add(PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES, &no_permissions);
    rules.Add(PROC_THREAD_ATTRIBUTE_HANDLE_LIST, handles, sizeof(handles));
    rules.Add(PROC_THREAD_ATTRIBUTE_JOB_LIST, &job);
    rules.Add(PROC_THREAD_ATTRIBUTE_CHILD_PROCESS_POLICY, &no_programs);
    rules.Add(PROC_THREAD_ATTRIBUTE_MITIGATION_POLICY, &protections);

    wchar_t numbers[64];
    swprintf_s(numbers, L"\" %llx %llx %llx ", reinterpret_cast<uintptr_t>(memory.get()),
               reinterpret_cast<uintptr_t>(wait.get()),
               reinterpret_cast<uintptr_t>(wake.get()));
    std::wstring command = L"\"" + path + numbers + mode;
    std::wstring environment = Environment();
    STARTUPINFOEXW start = {};
    start.StartupInfo.cb = sizeof(start);
    // No busy mouse pointer.
    start.StartupInfo.dwFlags = STARTF_FORCEOFFFEEDBACK;
    start.lpAttributeList = rules.list();
    PROCESS_INFORMATION started = {};
    Must(CreateProcessW(path.c_str(), command.data(), nullptr, nullptr, TRUE,
                        CREATE_UNICODE_ENVIRONMENT | EXTENDED_STARTUPINFO_PRESENT |
                            DETACHED_PROCESS,
                        environment.data(), SystemFolder().c_str(), &start.StartupInfo,
                        &started),
         "CreateProcess");
    process_ = Handle(started.hProcess);
    CloseHandle(started.hThread);
  }

  // Waits for the program's answer. kFailed also stands for any answer that makes no sense.
  Reply Wait(DWORD patience) {
    const HANDLE either[] = {wake_app_.get(), process_.get()};
    const DWORD woken = WaitForMultipleObjects(2, either, FALSE, patience);
    if (woken != WAIT_OBJECT_0) {
      DWORD code = 0;
      GetExitCodeProcess(process_.get(), &code);
      char text[64];
      sprintf_s(text, "the program ended with 0x%08lX", code);
      failure_ = woken == WAIT_TIMEOUT ? "no answer in time" : text;
      return Reply::kFailed;
    }
    const auto reply = static_cast<Reply>(*static_cast<volatile uint32_t*>(&shared_->reply));
    if (reply != Reply::kFailed) return reply;
    char where[sizeof(shared_->failed_at)];
    std::memcpy(where, shared_->failed_at, sizeof(where));
    where[sizeof(where) - 1] = 0;
    // Only what our own messages use, whatever the program wrote.
    for (char& letter : where) {
      if (letter != 0 && (letter < ' ' || letter > '~')) letter = '?';
    }
    char text[80];
    sprintf_s(text, "%s 0x%08lX", where, static_cast<unsigned long>(shared_->failure));
    failure_ = text;
    return Reply::kFailed;
  }

  Answer Finish(Answer answer) {
    job_ = Handle();
    return last_ = answer;
  }

  void Close() {
    // This ends the program.
    job_ = Handle();
    if (shared_) UnmapViewOfFile(shared_);
    shared_ = nullptr;
  }

  Handle memory_;
  Shared* shared_ = nullptr;
  Handle wake_program_;
  Handle wake_app_;
  Handle job_;
  Handle process_;
  Answer last_ = Answer::kNeedsKeyFrame;
  bool has_shown_ = false;
  std::string failure_;
};

}  // namespace

std::unique_ptr<Stream> StartStream(const std::wstring& path, std::string* failure,
                                    const std::wstring& mode) {
  try {
    auto stream = std::make_unique<StreamImpl>(path, mode);
    if (stream->IsReady()) return stream;
    *failure = stream->failure();
  } catch (const Failure& problem) {
    char text[128];
    sprintf_s(text, "%s 0x%08lX", problem.where, static_cast<unsigned long>(problem.code));
    *failure = text;
  } catch (const std::exception&) {
    *failure = "memory";
  }
  return nullptr;
}

}  // namespace hw_watch
