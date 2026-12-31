# Terminal part

A small program that runs a shell for the app, works out the screen, and gives the app finished
rows. It is for [sharing a terminal](../../docs/shared-terminal.md) in a call
([#747](https://github.com/Sinoffate/null9/issues/747)). Read that design before changing
anything here. The app starts it from its own folder, and only there. Its builds put it there if it
was built with `--release` before. Without it, the app offers no terminal, but can still watch
those of others.

It never gets a key, a token or a connection. The app treats what it says like something from a
stranger.

| File | What is in it |
| --- | --- |
| `src/protocol.rs` | What the app and the program say to each other |
| `src/run.rs` | Starts the shell, does what the app says, and ends |
| `src/screen.rs` | The screen, what each side has seen of it, and what the call may see |
| `src/old_text.rs` | Notices when Windows brings back text from a pause without saying so |
| `picture/` | The format of the rows, and the reader that checks every value |
| `src/answers.rs` | The few answers that programs in the shell get |
| `src/keys.rs` | What a key or pasted text sends to the shell |
| `src/process/` | Starting clean, the limit on memory, and ending the shell, for each system |

## How the app uses it

1. Start `null9-terminal` with pipes for its input and output, without the `NULL9_` variables,
   and say `start` with the size. It answers that it has started, or why not.
2. Ask for a `picture` for the window, and for the next one once it has come. An answer comes
   as soon as there is something new, so nobody needs a timer.
3. Say `look`. The answer is a picture of its own kind, with a number, and **never goes to the
   call.** Show it to the person. Once they agree to it, say `show` with `looked_at` and the
   number. The call may then see the screen, but only if it still is exactly that picture.
   Otherwise `Hidden` comes, with the reason "changed": look and ask again. A program that
   prints all the time never holds still, so offer to start with an empty screen, which is
   `show` with `empty`, and needs no look.
4. Ask for pictures for the call too, at most 10 times a second. They are ready to be sealed: at
   most 60 KB, and filled up. When someone starts to watch, and every 5 seconds while something
   changes, ask for a `whole` one.
5. For a pause, say `hide`, and **drop every picture for the call until `Hidden` comes.** Those
   were on their way. To go on, do step 3 again.
6. `Hidden` can also come by itself, with the reason "old text". Then text from a pause is back,
   which the person never agreed to, usually because a program that had the whole screen has
   ended. Treat it as a pause, and ask them. On Windows this comes a little more often than it
   must, because Windows doesn't say when it draws old text again.
7. Close the pipe to end it. The shell gets the system's normal sign, and is ended by force
   after 2 seconds. That also happens when the app or the program is killed.

If the program ends without saying why, it used too much memory or something in it failed. The
call goes on.

Draw the colors exactly as `Color::rgb` in `picture/` says, also for viewers. Text in the
color behind it is left out, and other colors could make two of them the same.

## Build and test it

You need Rust, and on Windows Visual Studio's C++ tools. Run Cargo in this folder, because one
setting for Windows is in `.cargo/`. Without it, the build stops and says so.

```sh
cargo build --examples
cargo test --workspace
```

The tests in `tests/terminal.rs` start the whole program, with a shell that does what each test
needs. Both are in `examples/made_up_shell.rs`. `cargo test --test terminal` alone does not
build that again after a change. The tests need 2 GB of free memory.

The reader in `picture/` is what stands between a harmful sharer and everyone who watches. After a
change there, let [cargo-fuzz](https://crates.io/crates/cargo-fuzz) look for messages that break it.
That needs Linux. The variable allows Rust's test features in the usual version:

```sh
cd picture
RUSTC_BOOTSTRAP=1 cargo fuzz run read -s none -- -max_len=61440 -max_total_time=300
```

The program refuses to run as an administrator. The one for the tests doesn't, because tests
often run as one.
