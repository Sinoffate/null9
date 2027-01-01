// Two people play together over a direct connection, for one try. README.md says how.
#include <algorithm>
#include <charconv>
#include <cstdio>
#include <iostream>
#include <mutex>
#include <string>

#include "card.hpp"
#include "code.hpp"
#include "jam.hpp"
#include "link.hpp"

#ifdef _WIN32
#include <windows.h>
#include <timeapi.h>
#endif

using std::string;

namespace {

std::mutex printing;

void print(const string &text) {
  std::lock_guard lock(printing);
  std::cout << text << std::endl;
}

struct Left {};  // The person has closed the input.

string ask(const string &question) {
  {
    std::lock_guard lock(printing);
    std::cout << question << " " << std::flush;
  }
  string line;
  if (!std::getline(std::cin, line)) throw Left{};
  const auto first = line.find_first_not_of(" \t\r");
  if (first == string::npos) return "";
  return line.substr(first, line.find_last_not_of(" \t\r") - first + 1);
}

std::optional<int> number(const string &text, int least, int most) {
  int value = 0;
  const auto [end, error] = std::from_chars(text.data(), text.data() + text.size(), value);
  if (error != std::errc{} || end != text.data() + text.size() || value < least || value > most) return {};
  return value;
}

int ask_number(const string &question, int least, int most, int otherwise) {
  for (;;) {
    const string answer = ask(question);
    if (answer.empty()) return otherwise;
    if (const auto value = number(answer, least, most)) return *value;
    print("Please type a number from " + std::to_string(least) + " to " + std::to_string(most) + ".");
  }
}

string ms(std::optional<double> value) {
  if (!value) return "not measured";
  char text[32];
  std::snprintf(text, sizeof text, "%.1f ms", *value);
  return text;
}
string ms(int samples, int rate) { return ms(samples * 1000.0 / rate); }

struct Result {
  std::optional<double> own, whole;
  string blocks;
};

// ---------------------------------------------------------------- choosing the sound card

string say(const Card &card, bool alone) {
  return std::to_string(card.in_block()) + " samples in (" + ms(card.in_block(), card.in_rate()) + "), " +
         std::to_string(card.out_block()) + " out (" + ms(card.out_block(), card.out_rate()) + "), " +
         (alone ? "alone" : "shared");
}

Device choose(const string &what, const std::vector<Device> &devices) {
  if (devices.empty()) throw std::runtime_error("There is no " + what + ".");
  string text = "\nWhich " + what + "?";
  for (size_t i = 0; i < devices.size(); i++) text += "\n  " + std::to_string(i + 1) + "  " + devices[i].name;
  print(text);
  return devices[static_cast<size_t>(ask_number("Number:", 1, static_cast<int>(devices.size()), 1) - 1)];
}

// Tries each block size for half a second, without a sound.
std::vector<std::pair<Way, string>> try_blocks(Devices &devices, const Device &in, const Device &out) {
  std::vector<std::pair<Way, string>> good;
  for (const bool alone : {true, false}) {
    std::vector<std::pair<int, int>> seen;
    for (const int block : {32, 48, 64, 96, 128, 192, 256, 480}) {
      std::atomic<int> played{0}, heard{0};
      const auto card = devices.open(in, out, {alone, block},
                                     {[&](float *to, int count) { std::fill_n(to, count * 2, 0.f); played += count; },
                                      [&](const float *, int, int count) { heard += count; }});
      if (!card) continue;
      const std::pair<int, int> real{card->in_block(), card->out_block()};
      if (std::find(seen.begin(), seen.end(), real) != seen.end()) continue;
      std::this_thread::sleep_for(std::chrono::milliseconds(300));  // Some cards need a moment.
      const int before_played = played, before_heard = heard;
      const double start = seconds();
      std::this_thread::sleep_for(std::chrono::milliseconds(500));
      const double should = (seconds() - start) * RATE;
      const auto fine = [&](int count, int size) { return std::abs(count - should) < 0.05 * should + 2 * size; };
      if (!fine(played - before_played, real.second) || !fine(heard - before_heard, real.first)) continue;
      seen.push_back(real);
      good.push_back({{alone, block}, say(*card, alone)});
    }
  }
  return good;
}

// ---------------------------------------------------------------- finding each other

struct Server { string host; uint16_t port; };

std::optional<Server> read_server(string text) {
  uint16_t port = 3478;
  if (const auto colon = text.find(':'); colon != string::npos) {
    const auto value = number(text.substr(colon + 1), 1, 65535);
    if (!value) return {};
    port = static_cast<uint16_t>(*value);
    text.resize(colon);
  }
  if (text.empty() || text.size() > 253) return {};
  for (char c : text)
    if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '-')) return {};
  return Server{text, port};
}

Server ask_server() {
  print("\nTo find each other over the internet, your programs need your internet addresses. A server can tell each of\n"
        "you your own. It can be the Null9 server that you use, or any STUN server.\n"
        "Leave this empty if you are both in the same home, or if you don't want to ask a server.");
  for (;;) {
    const string answer = ask("Address of the server:");
    if (answer.empty()) return {};
    const auto server = read_server(answer);
    if (!server) { print("That is not an address like voice.example.org or voice.example.org:3478."); continue; }
    print("The program will ask " + server->host + ", port " + std::to_string(server->port) + ", a few times a minute until you are connected.\n"
          "That server sees your internet address and when you ask. It gets no sound, no name and nothing about the other person.");
    if (const string yes = ask("Ask it? (y/n)"); yes == "y" || yes == "Y") return *server;
  }
}

// ---------------------------------------------------------------- together

void show(Jam &jam) {
  const auto ping = jam.pings.at(0.5);
  const float loud = jam.loudest.exchange(0);
  const int decibels = loud > 0 ? static_cast<int>(std::lround(20 * std::log10(loud))) : -100;
  print("  Ping " + ms(ping) + ", so about " + ms(ping ? std::optional(*ping / 2) : std::nullopt) + " one way. Wait for late packets " +
        ms(jam.player.wait, RATE) + ".\n  Gaps " + std::to_string(jam.player.gaps) + ", late packets " + std::to_string(jam.player.late) +
        ". Your input: " + (decibels <= -90 ? string("silent") : std::to_string(decibels) + " dB at most") + ", " +
        (jam.sending ? "the other person hears it" : "NOT sent") + ". Level " + std::to_string(jam.level) + ".");
}

constexpr const char *HELP =
    "\n  p        send your sound, or stop sending it\n"
    "  0 - 100  how loud you hear the other person\n"
    "  s        show how it goes\n"
    "  c        measure the whole delay with a cable\n"
    "  q        end";

string summary(const Jam &jam, const Result &result, double minutes, bool nearby, const string &could, const string &again) {
  const Player &p = jam.player;
  const int64_t expected = p.first < 0 ? 0 : p.newest - p.first + 1;
  const int64_t lost = std::max<int64_t>(0, expected - p.arrived);
  const auto share = [](int64_t part, int64_t whole) {
    char text[32];
    std::snprintf(text, sizeof text, "%.3f%%", whole ? 100.0 * static_cast<double>(part) / static_cast<double>(whole) : 0.0);
    return string(text);
  };
  char line[64];
  std::snprintf(line, sizeof line, "%.1f minutes", minutes);
  const auto ping = jam.pings.at(0.5);
  string text = "----- Null9 jam try, result 1 -----\n";
#ifdef _WIN32
  text += "System: Windows\n";
#else
  text += "System: Linux\n";
#endif
  text += "Blocks: " + result.blocks + "\n";
  text += string("Connected: ") + line + ", " + (nearby ? "in one network" : "over the internet") + "\n";
  text += "Whole delay, one way, with cables: " + ms(result.whole) + "\n";
  text += "Out of the own sound card and back in: " + ms(result.own) + "\n";
  text += "Way between the homes, one way: " + ms(ping ? std::optional(*ping / 2) : std::nullopt) + "\n";
  text += "Ping: middle " + ms(ping) + ", 1 of 20 above " + ms(jam.pings.at(0.95)) + ", 1 of 100 above " + ms(jam.pings.at(0.99)) + "\n";
  text += "Wait for late packets at the end: " + ms(p.wait, RATE) + "\n";
  text += "Lost packets: " + std::to_string(lost) + " of " + std::to_string(expected) + " (" + share(lost, expected) + ")\n";
  text += "Late packets: " + std::to_string(p.late) + "\n";
  std::snprintf(line, sizeof line, "%.1f a minute", minutes > 0 ? static_cast<double>(p.gaps) / minutes : 0.0);
  text += "Gaps: " + std::to_string(p.gaps) + ", " + line + ", " + share(p.filled, p.played) + " of the sound filled in\n";
  text += "Started over: " + std::to_string(p.jumps) + " times. Computer too slow: " + std::to_string(jam.stumbles) + " times\n";
  text += "Could we stay together? " + could + "\n";
  text += "Would I do it again? " + again + "\n";
  return text + "-----------------------------------";
}

// Only a few words, so that nothing private ends up in the text.
string ask_answer(const string &question) {
  switch (ask_number(question + "\n  1  yes\n  2  partly\n  3  no\nNumber (or just Enter to leave it out):", 1, 3, 0)) {
    case 1: return "yes";
    case 2: return "partly";
    case 3: return "no";
    default: return "no answer";
  }
}

// Measuring with cables takes both programs. The one whose code is higher goes first.
class CableTest {
 public:
  CableTest(Jam &jam, Link &link, Result &result, bool first) : jam_(jam), link_(link), result_(result), first_(first) {}
  ~CableTest() { finish(); }

  void start() {
    if (busy_) { print("  The test is already running."); return; }
    finish();
    busy_ = true;
    stop_ = false;
    thread_ = std::thread([this] { run(); });
  }
  // From the other program.
  void heard(Word word) {
    if (word == Word::ready) {
      if (!they_ready_.exchange(true) && !busy_) print("  The other person has their cable in and is waiting for yours. Type c.");
    } else if (word == Word::begin) {
      they_measure_ = true;
    } else if (word == Word::done) {
      they_done_ = true;
    }
  }
  void finish() {
    stop_ = true;
    if (thread_.joinable()) thread_.join();
  }

 private:
  Jam &jam_;
  Link &link_;
  Result &result_;
  const bool first_;
  std::thread thread_;
  std::atomic<bool> busy_{false}, stop_{false}, they_ready_{false}, they_measure_{false}, they_done_{false};

  bool wait(std::atomic<bool> &flag, int longest) {
    for (int i = 0; i < longest * 20 && !stop_; i++) {
      if (flag.exchange(false)) return true;
      std::this_thread::sleep_for(std::chrono::milliseconds(50));
    }
    return false;
  }
  void measure() {
    link_.say(Word::begin);
    std::this_thread::sleep_for(std::chrono::seconds(1));
    result_.whole = jam_.measure(Jam::Mode::far_test);
    if (result_.whole) *result_.whole /= 2;  // It went there and back.
    link_.say(Word::done);
  }
  bool mirror() {
    if (!wait(they_measure_, 60)) return false;
    jam_.mode = Jam::Mode::mirror;
    const bool done = wait(they_done_, 60);
    jam_.mode = Jam::Mode::own_test;  // Silent, and not sending.
    return done;
  }
  void run() {
    jam_.sending = false;
    they_measure_ = they_done_ = false;
    print("  Measuring your own sound card...");
    result_.own = jam_.measure(Jam::Mode::own_test);
    if (!result_.own) {
      print("  The test sound didn't come back. Is the cable in the right input, and is that input turned up?\n"
            "  Check it, then type c again.");
    } else {
      print("  Out and back in: " + ms(result_.own) + ". Now both programs together, as soon as the other person has typed c too.");
      link_.say(Word::ready);
      bool good = wait(they_ready_, 600);
      if (good) {
        if (first_) { measure(); good = mirror(); } else { good = mirror(); if (good) measure(); }
        if (!stop_)
          print(good && result_.whole ? "  Whole delay, one way: " + ms(result_.whole) + "."
                                      : string("  That didn't work. Check both cables, then both type c again."));
      }
      if (!stop_) print("  Take the cable out and put your headphones back in. Then type a level and p. You are at level 0.");
    }
    jam_.level = 0;
    jam_.mode = Jam::Mode::play;
    busy_ = false;
  }
};

struct Options {
  bool made_up = false;
  int block = 128, cable = 240;
  double fast = 1;
};

int run(const Options &options) {
  print("Null9 jam try. Two people play together, once. Nothing is recorded.\n"
        "Use headphones and a network cable. Take your headphones off your ears until you have set the level.");

  std::unique_ptr<Devices> devices;
  std::vector<Device> chosen;
  Way way;
  if (!options.made_up) {
    devices = std::make_unique<Devices>();
    chosen.push_back(choose("input, where your instrument or microphone is", devices->inputs()));
    chosen.push_back(choose("output, where your headphones are", devices->outputs()));
    print("\nTrying how small the blocks of your sound card can be. That takes up to 15 seconds.");
    const auto ways = try_blocks(*devices, chosen[0], chosen[1]);
    if (ways.empty()) throw std::runtime_error("The sound card doesn't work with this program. Close other programs that use it, and try again.");
    string text = "These work. Smaller is faster, \"alone\" means that no other program can use the card meanwhile:";
    for (size_t i = 0; i < ways.size(); i++) text += "\n  " + std::to_string(i + 1) + "  " + ways[i].second;
    print(text + "\nIf you hear crackling later, start again and take a bigger one.");
    way = ways[static_cast<size_t>(ask_number("Number:", 1, static_cast<int>(ways.size()), 1) - 1)].first;
  }

  // The order matters: whatever calls into something else has to go before it does.
  Result result;
  std::unique_ptr<Link> link;
  Jam jam([&link](const uint8_t *data, size_t size) { link->send_sound(data, size); });
  const Sounds sounds{[&jam](float *out, int count) { jam.play(out, count); },
                      [&jam](const float *in, int inputs, int count) { jam.hear(in, inputs, count); }};
  const auto card = options.made_up ? made_up_card(options.block, options.fast, options.cable, sounds)
                                    : devices->open(chosen[0], chosen[1], way, sounds);
  if (!card) throw std::runtime_error("The sound card stopped working. Try again.");
  result.blocks = say(*card, way.alone) + (options.made_up ? ", made up" : "");
  std::this_thread::sleep_for(std::chrono::milliseconds(200));
  if (jam.inputs > 1)
    jam.input = ask_number("\nWhich input of the card? 1 to " + std::to_string(jam.inputs) + ", or 0 for the first two as left and right:", 0, jam.inputs, 1);

  const Server server = ask_server();
  link = std::make_unique<Link>(server.host, server.port);
  print("\nOne moment...");
  const auto mine = link->own_code();
  if (!mine) throw std::runtime_error("This computer has no network that the program can use.");
  if (!server.host.empty() && std::none_of(mine->addresses.begin(), mine->addresses.end(), [](const Address &a) { return a.public_; }))
    print("The server didn't tell a new address. If you can't connect, that may be why.");
  print("\nYour code, for this one try. It holds your network addresses, so send it to the other person privately,\n"
        "and don't post it anywhere:\n\n" + write_code(*mine) + "\n");
  std::optional<Code> theirs;
  while (!theirs) {
    theirs = read_code(ask("Paste the other person's code:"));
    if (!theirs) print("That code isn't complete. Copy it again, from \"jam1.\" to its end.");
    else if (theirs->fingerprint == mine->fingerprint) { print("That is your own code."); theirs.reset(); }
  }
  ask("\nTell each other when you are both here. Then both press Enter, at about the same time.");

  std::atomic<bool> over{false};
  CableTest cable(jam, *link, result, mine->fingerprint > theirs->fingerprint);
  struct Closing { Link &link; ~Closing() { link.stop(); } } closing{*link};  // Before anything that it calls goes.
  link->on_sound = [&jam](const uint8_t *data, size_t size) { jam.got(data, size); };
  link->on_word = [&](Word word) {
    if (word == Word::bye) { if (!over.exchange(true)) print("\n  The other person has ended it. Type q for the result."); }
    else cable.heard(word);
  };
  link->on_end = [&] { if (!over.exchange(true)) print("\n  The connection has ended. Type q for the result."); };
  link->connect(*theirs);
  print("Connecting. This takes up to 40 seconds...");
  if (!link->wait_until_open(std::chrono::seconds(45))) {
    over = true;
    throw std::runtime_error("No connection. Some home networks don't allow a direct one. Start again, both of you, with new codes.\n"
                             "If you left the server empty, give one this time.");
  }
  const string digits = link->digits();
  if (digits.empty()) throw std::runtime_error("The program could not make the digits to compare. Start again, both of you.");
  print("\nConnected. Now make sure that nobody sits in between. You both see these digits. Read them to each other,\n"
        "in a call where you know each other's voice:\n\n    " + digits + "\n");
  for (;;) {
    const string same = ask("Are all of them the same? (y/n)");
    if (same == "y" || same == "Y") break;
    if (same == "n" || same == "N")
      throw std::runtime_error("Then somebody may have changed your codes on the way, and could listen. No sound was sent. Start again, both of\n"
                               "you, and send the codes in another way.");
  }
  jam.connected();
  const double start = seconds();
  const bool nearby = link->nearby();
  print("\nReady. Nobody hears anything yet. Put your headphones on, type 10 for a quiet start and go up from there.\n"
        "Then type p, so that the other person hears you.\n" + string(HELP));
  for (;;) {
    string line;
    try { line = ask(">"); } catch (const Left &) { line = "q"; }
    if (line == "q") break;
    if (line == "p") {
      jam.sending = !jam.sending;
      print(jam.sending ? "  The other person hears you now." : "  The other person doesn't hear you any more.");
    } else if (line == "s") {
      show(jam);
    } else if (line == "c") {
      print("  For this test, plug a cable from your headphone output into your input. The other person does the same.\n"
            "  The program then plays short loud clicks, whatever level you set, so nobody may wear headphones.");
      try { line = ask("  Type cable when it is in, or anything else to go back:"); } catch (const Left &) { break; }
      if (line == "cable") cable.start();
    } else if (const auto level = number(line, 0, 100)) {
      jam.level = *level;
      print("  Level " + line + ".");
    } else if (!line.empty()) {
      print(HELP);
    }
  }
  const double minutes = (seconds() - start) / 60;
  over = true;
  cable.finish();
  jam.level = 0;
  link->say(Word::bye);
  std::this_thread::sleep_for(std::chrono::milliseconds(300));
  string could = "no answer", again = "no answer";
  try {
    could = ask_answer("\nCould you stay together?");
    again = ask_answer("Would you do it again?");
  } catch (const Left &) {
  }
  print("\nCopy this text and send it to whoever asked you to try. It has no addresses, names or devices in it.\n\n" +
        summary(jam, result, minutes, nearby, could, again) + "\n");
  if (!options.made_up) try { ask("Press Enter to close."); } catch (const Left &) {}
  return 0;
}

}  // namespace

int main(int count, char **arg) {
#ifdef _WIN32
  SetConsoleOutputCP(CP_UTF8);
  timeBeginPeriod(1);
#endif
  Options options;
  // For trying the program without a sound card: --made-up [block] [speed in millionths] [cable in samples]
  if (count > 1 && string(arg[1]) == "--made-up") {
    options.made_up = true;
    if (count > 2) options.block = number(arg[2], 16, 2048).value_or(options.block);
    if (count > 3) options.fast = 1 + number(arg[3], -1000, 1000).value_or(0) / 1e6;
    if (count > 4) options.cable = number(arg[4], 1, 48000).value_or(options.cable);
  }
  try {
    return run(options);
  } catch (const Left &) {
    return 1;
  } catch (const std::exception &error) {
    print(string("\n") + error.what());
    if (!options.made_up) try { ask("Press Enter to close."); } catch (const Left &) {}
    return 1;
  }
}
