# Extension trial

This tries whether add-ons that people write for Null9 can run without being able to reach
anything, for [#598](https://github.com/Sinoffate/null9/issues/598). The
[plan](../../docs/plans/saves-looks-and-extensions.md#extensions) has the rules. Nothing here is
part of the app.

- `null9-extension` is the locked program. It takes one add-on, answers once and ends.
- `src/launch/mod.rs` is the app's side. It starts that program and believes nothing that it says.
- `break-out` stands for an add-on that has broken out of the engine. Only the tests use it.

## Result

**It works on Linux and Windows, and a run is too short to notice.** What speaks against it is
that nobody has audited this version of the engine, see [below](#the-engine).

The tests, on both systems:

| An add-on that | What happens |
| --- | --- |
| loops for ever, also before it is asked to run | Stopped |
| takes too much memory | Stopped |
| imports what is not on the list | Refused before it runs |
| imports a right that the person did not give | Refused before it runs |
| makes a mistake, or is damaged | Only that run ends |

| A program that has broken out and tries to | What happens |
| --- | --- |
| read, list or write the person's files | Fails |
| reach this computer or the internet | Fails |
| start a program, or look at the app | Fails |
| make new machine code, or take 512 MB of memory | Fails |
| read the app's environment | Finds only the two variables below, on Windows |

## How it is locked in

```text
app: launch    ──add-on, text──▶ null9-extension: Wasmi ──▶ add-on
     checks    ◀──plain text───
```

There are two walls. The first is WebAssembly: an add-on only has its own memory and the
functions that we give it. The second is for the day when someone finds a hole in the first. The
system then stops what the program itself tries:

| | Linux | Windows |
| --- | --- | --- |
| How | The program gives up all calls to the system but nine, before it says that it is ready | The app starts it in an AppContainer without any permission |
| Files, network, other programs | No call that opens, connects or starts | Refused by the container and the job |
| New machine code | Refused | Refused |
| Memory | 128 MB | 128 MB |
| What is left, as far as we know | Two pipes to the app, and those nine calls | Two pipes to the app, Windows' own files, the kernel, and services that let such a container in |

- **No lock, no add-on.** The app sends nothing before the program has said that it is locked in.
- **The app's environment** stays out. Only on Windows, two variables go in, to start the
  program and find Windows' own parts: `SystemRoot`, and `LOCALAPPDATA`, whose path has the name of
  the person's account. Nothing else that the app has open gets in.
- **Each run is a new program,** so nothing stays from the one before. Windows also makes a folder
  for each container. The app deletes it before the program gets an add-on.
- **After 5 seconds** the app ends the program, whatever it is doing.

## What an add-on can do

An add-on is one WebAssembly file of up to 1 MB. [shout.wat](tests/shout.wat) is a whole one. It
exports its `memory` and a function `run`, and imports what it needs from `null9`:

| Import | Is it a right? | What it does |
| --- | --- | --- |
| `typed_text(at, room) -> size` | Yes | Writes what the person typed to `at`, up to `room` bytes, and says how long all of it is |
| `message_text(at, room) -> size` | Yes | The same with the words of one message |
| `answer(at, size)` | No, every add-on may | Takes the answer |

**The imports are the rights.** An add-on can't use what it doesn't import. An add-on that breaks
the engine while it is read could still show fewer rights than it asks for. It gains nothing by that: the
app only ever sends what the person gave, and the lock holds. Anything else that it imports makes the program refuse it, before any
of it runs. The locked program reads the imports, too, because a strange file should not be taken
apart inside the app.

| Limit | Value | What happens |
| --- | --- | --- |
| Work | 500 million steps, well under a second here | Stopped |
| Memory | 16 MB | Stopped |
| Text for it | 64 KB | The rest is cut off |
| Answer | 16 KB of plain text | Refused if it is longer, or has control or invisible characters |

## The engine

[Wasmi](https://github.com/wasmi-labs/wasmi) 2.0.6 runs the add-on step by step and makes no
machine code. That is why the system can forbid new machine code.

- **Licences:** Wasmi and all that it brings in are under MIT or Apache 2.0. `seccompiler`, for the
  lock on Linux, is under Apache 2.0 or BSD 3-Clause. `cargo deny` allows only these.
- **Known problems:** none in RustSec for these versions, checked on 2026-12-30.
- **Audits:** its page names two, of versions 0.31 and 0.36 to 0.38. Version 2 has a new core, and
  we found no audit of it. So the second wall is not optional.
- **What it brings in:** 7 small packages, and none that is for one system only.
- **Left out:** its reader for add-ons as text, which only the tests use.

## Size and speed

Measured on 2026-12-30. Linux was a cloud machine with 4 cores, Windows one of GitHub's.

| | Linux | Windows |
| --- | --- | --- |
| Size of the program | 1.5 MB | 1.2 MB |
| Reading the rights, middle of 200 | 1.6 ms | 11 ms |
| A run with 200 letters, middle of 200 | 1.8 ms | 10 ms, once 0.17 s |
| 50 million turns of a small loop | 0.16 s | 0.14 s |
| An endless loop is stopped after | 0.62 s | 0.49 s |

## Not known yet

- **A real computer with Windows 10 or 11.** The tests ran on Windows Server 2025.
- **More of Windows.** Nothing filters the calls to its kernel, as on Linux. We have not tried what
  a program in the container can do with sound, the registry, the clipboard or the pipes of other
  programs.
- **Virus protection.** It distrusted other programs of ours before, and nobody has tried this one.
- **How it looks inside a Flatpak or Snap.** The lock on Linux needs nothing from the desktop, but
  we have not tried.
- **Add-ons in other languages.** Rust and C can make files like this. We only wrote them by hand.

## What a real version needs

- A guide and a way to try an add-on without a server, as the plan says.
- `security-engineer` decides whether an engine without a fresh audit is good enough behind the
  second wall.
- On Windows, a program that the app starts at the same moment could inherit our pipes, unless the
  app starts all its programs with a list of what they get. And if the app dies between making a
  container and deleting its folder, the folder stays, so the app should look for old ones when it
  starts.
- On Linux, writing to a program that has ended can end the app too, unless the app ignores the
  signal for that. Rust programs do, Flutter's may not.

## Test it

```sh
cd tests/extensions
cargo test --release
cargo build --release && cargo run --release --example measure
```

Each attempt to break out also runs without the lock, where it has to work. Otherwise the test
would prove nothing.
