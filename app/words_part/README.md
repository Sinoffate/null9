# Words part

A small program that reads the words in a picture, so that people can find it later
([#909](https://github.com/Sinoffate/null9/issues/909)). It uses
[Tesseract](https://github.com/tesseract-ocr/tesseract) and
[Leptonica](https://github.com/DanBloomberg/leptonica), which are written in C++ and C, and
pictures come from strangers. So it runs apart from the app and can reach nothing. The rules are
in the [security model](../../docs/security-model.md#words-in-pictures).

The app's side is in `app/lib/picture_words/`. It asks for the words once someone adds a picture to a
message in a channel, only with the switch "Try what comes after 0.5.0". One picture is read after another.

```text
app: opens the picture ──grey pixels──▶ null9-words ──▶ null9-words locked: Tesseract
                       ◀──plain text───  checks      ◀──
```

The program has two halves. The app starts the first, which starts the second in a lock, ends it
after 3 seconds and believes nothing that it says. Only the second reads the picture.

| File | What is in it |
| --- | --- |
| `build.rs` | Gets Tesseract, Leptonica and the data of the languages, checks their hashes and builds them |
| `src/main.rs` | The two halves |
| `src/wire.rs` | What they and the app say to each other |
| `src/launch/` | Starts the locked half and checks its answer, for each system |
| `src/lock/` | The lock, for each system |
| `src/languages.rs` | Which language goes with the system's |
| `src/reader.cpp` | Hands the pixels to Tesseract |
| `src/words.rs` | Decides which words count |
| `examples/break_out.rs` | Stands for a picture that has taken over Tesseract. Only the tests use it |

## How the app uses it

1. Start `null9-words` without arguments. On Windows it needs `LOCALAPPDATA` and `SystemRoot`.
2. Write the length of the system's language as one byte and its name, such as `de-AT`. Then the
   width and the height, each as four bytes with the lowest first, and a byte for each pixel.
3. Read the length of the words, as four bytes, and the words. **If it says nothing, there are no
   words.** It never says why.

It takes up to 16.7 million pixels and sides of up to 16,000. It gives up to 8,000 characters, as
the server takes no more. If the app ends it, the locked half ends too.

## How it is locked in

The way is that of the [extension trial](../../tests/extensions/README.md#how-it-is-locked-in).

| | Linux | Windows |
| --- | --- | --- |
| How | It gives up all calls to the system but nine, before it says that it is ready | The first half starts it in an AppContainer without any permission |
| Files, network, other programs | No call that opens, connects or starts | Refused by the container and the job |
| New machine code | Refused | Refused |
| Memory | 384 MB | 384 MB |
| After a crash | No copy of its memory | No copy of its memory, no window |

- **No lock, no picture.** The pixels only go in once the program has said that it is locked in.
- **No data from outside.** The data of the languages is a part of the program, so it opens no file
  and nobody can give it another one.
- **No picture files.** Neither library is built with code for PNG, JPEG or any other format, for
  downloads or for archives.
- **It steps back.** A call or a game gets the processor first.

## Which words count

Tesseract also finds "words" in leaves, bricks and icons, nearly all of them very short. A word of
up to three letters only counts if Tesseract is at least 60 % sure of it.

On [20 real screenshots](https://github.com/Sinoffate/null9/issues/909#issuecomment-8244831993) of
games, logs and chats it finds 9.0 of 10 words. In a picture of a game, 13 words come out on average
that are not there. Without the rule there were 57.

## Languages

English is always read, and the language of the system if it is Chinese (simplified), French, German,
Italian, Japanese, Korean, Portuguese, Russian or Spanish. These ten take 25 MB, or 11 MB of the
download. For all other languages only English is read. To add one, put it into `build.rs` and
`src/languages.rs`.

## Speed and size

Measured on 2026-12-31, on a cloud machine with 4 cores.

| Picture | Time | Most memory |
| --- | --- | --- |
| The 20 real screenshots | 0.1 to 1.3 s | 80 MB for the slowest one |
| 3840 x 2160, a game | 1.8 s | 190 MB |
| 5120 x 2880, a full log | 2.0 s | 200 MB |
| 4096 x 4096, full of small letters | ended after 3 s, no words | |

## Why this Leptonica

Its newest release, 1.87.0, is a year old. It has CVE-2026-137063 and CVE-2026-112213, and lacks
more than 300 later changes. We use commit `0597961` of 2026-12-30, the newest when we looked. These
are the fixes that matter without picture files, because Tesseract draws and cuts with this code:

- `69c035d` and `9b56d33`: sizes that are too large when one picture is copied into another
- `59f7f4d`: the same when boxes are worked out
- `5e360ff`: the same when a picture is made larger or smaller
- `444fba9`, `fc369db` and `e9df618`: the same in sums, filters and counts of pixels
- `90c992b` and `6b7b9bc`: writing behind the end of a list of points
- `a0ca522`: writing before the start of a picture when its border is set

## Look for new versions

Dependabot only follows the crates. Before each release, and when a problem becomes known, look at
the [releases of Tesseract](https://github.com/tesseract-ocr/tesseract/releases), its
[security advisories](https://github.com/tesseract-ocr/tesseract/security/advisories) and the
[changes in Leptonica](https://github.com/DanBloomberg/leptonica/commits/master). Take a release of
Leptonica again once there is one after 1.87.0.

1. Change the commit in `build.rs`. The build then fails, because the hash is another one.
2. Look at what has changed. Get the hash with
   `curl -L https://codeload.github.com/<project>/tar.gz/<commit> | gunzip | sha256sum`.
3. Run the tests, and ask a security engineer to review the change.

## Build and test it

You need Rust, CMake, `curl` and a C++ compiler, which on Windows is Visual Studio's. Run Cargo in
this folder, because one setting for Windows is in `.cargo/`. The first build takes a few minutes and
downloads 40 MB, which it keeps in `sources/`.

```sh
cargo test --release
cargo build --release
(cd .. && NULL9_WORDS_PART=$PWD/words_part/target/release/null9-words flutter test test/picture_words)
```

Each attempt to break out also runs without the lock, where it has to work. Otherwise the test would
prove nothing. The build of the app puts the program next to the app if it is there. Without it, the
app reads no words. On GitHub, the app builds do both steps.

The tests send 2,000 odd pictures through the whole program. On 2026-12-31 we also read 3,000 others
with builds of both libraries that look for mistakes with memory (AddressSanitizer and
UndefinedBehaviorSanitizer). They found none.

## Not known yet

- **A real computer with Windows 10 or 11.** The tests ran on Windows Server 2022 and 2025.
- **Virus protection.** It distrusted other programs of ours before. Microsoft Defender scans this one
  on GitHub, but does more on people's computers.
- **More of Windows.** Nothing filters the calls to its kernel, as on Linux.
- **Android.** It has no such program yet. First, `security-engineer` has to agree to a way to lock it
  in, and someone has to try a real, middling phone.
