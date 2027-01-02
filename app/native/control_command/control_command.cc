#include "control_command.h"

#include <cstdio>
#include <cstdlib>
#include <cstring>

#ifdef _WIN32
#include <windows.h>
#else
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>
#endif

namespace {

// Joining a call is the slowest. The app always answers before this.
constexpr int kLongestWaitSeconds = 30;
// The app takes no longer line.
constexpr size_t kLongestName = 400;
constexpr size_t kLongestKeyFile = 1024;

constexpr char kUsage[] =
    "Usage: null9 [--key-file FILE] COMMAND\n"
    "Commands: mute, unmute, deafen, undeafen, leave, join NAME, join-open NAME,\n"
    "sound NAME, sound stop, cover, uncover, state\n"
    "FILE holds the key of this program, from Null9 settings, under Control pad.\n"
    "\"-\" reads it from the input. NULL9_KEY_FILE can name the file instead.\n";

struct Word {
  const char* text;
  bool has_name;
};
constexpr Word kWords[] = {
    {"mute", false},     {"unmute", false}, {"deafen", false},
    {"undeafen", false}, {"leave", false},  {"join", true},
    {"join-open", true}, {"sound", true},   {"cover", false},
    {"uncover", false},  {"state", false},
};
constexpr char kKeyFile[] = "--key-file";

const Word* FindWord(const std::string& text) {
  for (const Word& word : kWords) {
    if (text == word.text) return &word;
  }
  return nullptr;
}

#ifdef _WIN32

std::wstring Utf16(const std::string& text) {
  const int length = MultiByteToWideChar(
      CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  std::wstring wide(length, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      wide.data(), length);
  return wide;
}

std::string Variable(const wchar_t* name) {
  std::wstring value(32768, L'\0');
  value.resize(GetEnvironmentVariableW(name, value.data(),
                                       static_cast<DWORD>(value.size())));
  const int length = WideCharToMultiByte(
      CP_UTF8, 0, value.data(), static_cast<int>(value.size()), nullptr, 0,
      nullptr, nullptr);
  std::string text(length, '\0');
  WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()),
                      text.data(), length, nullptr, nullptr);
  return text;
}

// The app has no console of its own. This is where a script or a console that started it
// reads, if there is one.
void Say(DWORD stream, const std::string& text) {
  HANDLE output = GetStdHandle(stream);
  HANDLE console = INVALID_HANDLE_VALUE;
  if (!output || output == INVALID_HANDLE_VALUE) {
    output = console =
        CreateFileW(L"CONOUT$", GENERIC_READ | GENERIC_WRITE,
                    FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
                    0, nullptr);
  }
  if (output == INVALID_HANDLE_VALUE) return;
  DWORD written = 0;
  WriteFile(output, text.data(), static_cast<DWORD>(text.size()), &written,
            nullptr);
  if (console != INVALID_HANDLE_VALUE) CloseHandle(console);
}
void Answer(const std::string& text) { Say(STD_OUTPUT_HANDLE, text); }
void Complain(const std::string& text) { Say(STD_ERROR_HANDLE, text); }

bool ReadKeyFile(const std::string& path, std::string* text,
                 std::string* problem) {
  const bool is_input = path == "-";
  HANDLE file = is_input
                    ? GetStdHandle(STD_INPUT_HANDLE)
                    : CreateFileW(Utf16(path).c_str(), GENERIC_READ,
                                  FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                                  FILE_ATTRIBUTE_NORMAL, nullptr);
  if (!file || file == INVALID_HANDLE_VALUE) {
    *problem = "The file with the key could not be read.\n";
    return false;
  }
  text->resize(kLongestKeyFile);
  DWORD all = 0, got = 0;
  while (all < text->size() &&
         ReadFile(file, &(*text)[all], static_cast<DWORD>(text->size()) - all,
                  &got, nullptr) &&
         got > 0) {
    all += got;
  }
  text->resize(all);
  if (!is_input) CloseHandle(file);
  return true;
}

// The account that runs |process|. Empty if Windows doesn't say, as for other people.
std::vector<BYTE> UserOf(HANDLE process) {
  std::vector<BYTE> user;
  HANDLE token = nullptr;
  if (!process || !OpenProcessToken(process, TOKEN_QUERY, &token)) return user;
  DWORD size = 0;
  GetTokenInformation(token, TokenUser, nullptr, 0, &size);
  user.resize(size);
  if (size == 0 ||
      !GetTokenInformation(token, TokenUser, user.data(), size, &size)) {
    user.clear();
  }
  CloseHandle(token);
  return user;
}

// Whether the same person runs the other end of |pipe|. Anyone on the computer could have
// made one with this name first, to get the key.
bool IsOwn(HANDLE pipe) {
  ULONG server = 0;
  if (!GetNamedPipeServerProcessId(pipe, &server)) return false;
  HANDLE process =
      OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, server);
  const std::vector<BYTE> theirs = UserOf(process);
  if (process) CloseHandle(process);
  const std::vector<BYTE> own = UserOf(GetCurrentProcess());
  return !theirs.empty() && !own.empty() &&
         EqualSid(reinterpret_cast<const TOKEN_USER*>(theirs.data())->User.Sid,
                  reinterpret_cast<const TOKEN_USER*>(own.data())->User.Sid);
}

// How much of |bytes| went through |pipe|, which was opened for work that goes on by itself.
// Zero after |patience| milliseconds, as a plain read or write would wait for ever if the app
// hangs. Windows wakes this up at once. Looking again every few milliseconds took longer.
DWORD Move(HANDLE pipe, bool is_read, char* bytes, DWORD size, DWORD patience) {
  OVERLAPPED work = {};
  work.hEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (!work.hEvent) return 0;
  const BOOL is_done = is_read ? ReadFile(pipe, bytes, size, nullptr, &work)
                               : WriteFile(pipe, bytes, size, nullptr, &work);
  DWORD moved = 0;
  if (is_done || GetLastError() == ERROR_IO_PENDING) {
    if (WaitForSingleObject(work.hEvent, patience) != WAIT_OBJECT_0) {
      CancelIoEx(pipe, &work);
    }
    // Waits for the end of it also when called off, as Windows writes into |work| until then.
    if (!GetOverlappedResult(pipe, &work, &moved, TRUE)) moved = 0;
  }
  CloseHandle(work.hEvent);
  return moved;
}

// What the app answers to |line|. Empty if it could not be asked.
std::string Ask(std::string line) {
  DWORD session = 0;
  if (!ProcessIdToSessionId(GetCurrentProcessId(), &session)) return "";
  const std::wstring name =
      L"\\\\.\\pipe\\null9-control-" + std::to_wstring(session);
  const ULONGLONG start = GetTickCount64();
  HANDLE pipe = INVALID_HANDLE_VALUE;
  // Someone else may be asking, and the app makes more room within a moment.
  while (true) {
    // The other end may know who asks, and no more.
    pipe = CreateFileW(name.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr,
                       OPEN_EXISTING,
                       FILE_FLAG_OVERLAPPED | SECURITY_SQOS_PRESENT |
                           SECURITY_IDENTIFICATION,
                       nullptr);
    if (pipe != INVALID_HANDLE_VALUE) break;
    if (GetLastError() != ERROR_PIPE_BUSY ||
        GetTickCount64() - start > 2000) {
      return "";
    }
    Sleep(5);
  }
  std::string answer;
  const ULONGLONG longest = kLongestWaitSeconds * 1000ull;
  const auto left = [start, longest] {
    const ULONGLONG gone = GetTickCount64() - start;
    return static_cast<DWORD>(gone < longest ? longest - gone : 0);
  };
  const DWORD size = static_cast<DWORD>(line.size());
  if (IsOwn(pipe) && Move(pipe, false, line.data(), size, left()) == size) {
    char part[256];
    while (answer.find('\n') == std::string::npos && answer.size() < 256) {
      const DWORD got = Move(pipe, true, part, sizeof(part), left());
      if (got == 0) break;
      answer.append(part, got);
    }
  }
  CloseHandle(pipe);
  return answer;
}

#else

std::string Variable(const char* name) {
  const char* value = getenv(name);
  return value == nullptr ? "" : value;
}

void Answer(const std::string& text) { fputs(text.c_str(), stdout); }
void Complain(const std::string& text) { fputs(text.c_str(), stderr); }

bool ReadKeyFile(const std::string& path, std::string* text,
                 std::string* problem) {
  const bool is_input = path == "-";
  FILE* file = is_input ? stdin : fopen(path.c_str(), "re");
  struct stat about;
  if (file == nullptr || fstat(fileno(file), &about) != 0) {
    *problem = "The file with the key could not be read.\n";
    if (file != nullptr && !is_input) fclose(file);
    return false;
  }
  if (!is_input && (about.st_mode & 077) != 0) {
    *problem =
        "Other people on this computer may read the file with the key. Run "
        "\"chmod 600\" on it.\n";
    fclose(file);
    return false;
  }
  text->resize(kLongestKeyFile);
  text->resize(fread(&(*text)[0], 1, text->size(), file));
  if (!is_input) fclose(file);
  return true;
}

// What the app answers to |line|. Empty if it could not be asked.
std::string Ask(const std::string& line) {
  const std::string folder = Variable("XDG_RUNTIME_DIR");
  sockaddr_un place = {};
  place.sun_family = AF_UNIX;
  const std::string path = folder + "/null9-control";
  if (folder.empty() || folder[0] != '/' ||
      path.size() >= sizeof(place.sun_path)) {
    return "";
  }
  memcpy(place.sun_path, path.c_str(), path.size() + 1);
  const int link = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
  if (link < 0) return "";
  timeval longest = {kLongestWaitSeconds, 0};
  setsockopt(link, SOL_SOCKET, SO_RCVTIMEO, &longest, sizeof(longest));
  setsockopt(link, SOL_SOCKET, SO_SNDTIMEO, &longest, sizeof(longest));
  ucred other = {};
  socklen_t size = sizeof(other);
  std::string answer;
  // The key goes to nobody else.
  if (connect(link, reinterpret_cast<sockaddr*>(&place), sizeof(place)) == 0 &&
      getsockopt(link, SOL_SOCKET, SO_PEERCRED, &other, &size) == 0 &&
      other.uid == getuid() &&
      send(link, line.data(), line.size(), MSG_NOSIGNAL) ==
          static_cast<ssize_t>(line.size())) {
    char part[256];
    while (answer.find('\n') == std::string::npos && answer.size() < 256) {
      const ssize_t got = recv(link, part, sizeof(part), 0);
      if (got <= 0) break;
      answer.append(part, static_cast<size_t>(got));
    }
  }
  close(link);
  return answer;
}

#endif

// Only what a key can have. Some editors and shells add marks that nobody sees.
std::string KeyIn(const std::string& text) {
  std::string key;
  for (const char one : text) {
    if ((one >= 'a' && one <= 'z') || (one >= '0' && one <= '9')) key += one;
  }
  return key;
}

}  // namespace

ControlCommand ReadControlCommand(const std::vector<std::string>& arguments) {
  ControlCommand command;
  if (arguments.empty() ||
      (arguments[0] != kKeyFile && FindWord(arguments[0]) == nullptr)) {
    return command;
  }
  command.is_meant = true;
  command.problem = kUsage;
  size_t at = 0;
  if (arguments[0] == kKeyFile) {
    if (arguments.size() < 3 || arguments[1].empty()) return command;
    command.key_file = arguments[1];
    at = 2;
  }
  const Word* word = FindWord(arguments[at]);
  if (word == nullptr || arguments.size() != at + (word->has_name ? 2 : 1)) {
    return command;
  }
  if (word->has_name) {
    const std::string& name = arguments[at + 1];
    if (name.empty() || name.size() > kLongestName ||
        name.find_first_of(std::string("\r\n\0", 3)) != std::string::npos) {
      return command;
    }
    command.name = name;
  }
  command.word = word->text;
  command.problem.clear();
  return command;
}

bool RunControlCommand(const std::vector<std::string>& arguments,
                       int* exit_code) {
  ControlCommand command = ReadControlCommand(arguments);
  if (!command.is_meant) return false;
  *exit_code = 2;
  if (!command.problem.empty()) {
    Complain(command.problem);
    return true;
  }
  if (command.key_file.empty()) {
#ifdef _WIN32
    command.key_file = Variable(L"NULL9_KEY_FILE");
#else
    command.key_file = Variable("NULL9_KEY_FILE");
#endif
  }
  if (command.key_file.empty()) {
    Complain(
        "Say where the key of this program is, with --key-file or "
        "NULL9_KEY_FILE.\n");
    return true;
  }
  std::string text, problem;
  if (!ReadKeyFile(command.key_file, &text, &problem)) {
    Complain(problem);
    return true;
  }
  std::string line = "null9 1 " + KeyIn(text) + " " + command.word;
  if (!command.name.empty()) line += " " + command.name;
  const std::string answer = Ask(line + "\n");
  if (answer.empty() || answer.back() != '\n') {
    Complain("Null9 does not run, or lets no programs in.\n");
    return true;
  }
  Answer(answer);
  *exit_code = answer == "refused\n" ? 1 : 0;
  return true;
}
