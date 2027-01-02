# Dependencies

Third-party parts we have checked, on 2026-12-26. Check again when a version changes
and before each release. "None found" means no entry for that version in the RustSec or
Go vulnerability databases. We had no such database for the Dart packages. RustSec has no
entries at all for OpenMLS, although it has had problems, so neither it nor `cargo audit`
would warn us.

| Part | Version | Licence | Known problems | Notes |
| --- | --- | --- | --- | --- |
| LiveKit server | 1.14.1 | Apache 2.0 | None found | Set our own STUN server, or it uses a third party's |
| LiveKit command-line tool | 2.20.2 | Apache 2.0 | Not checked yet | Plays the people in the load test. Not part of what we ship |
| libdatachannel | 0.25.1 | MPL 2.0. Brings in libjuice and plog (MPL 2.0, MIT) and usrsctp (BSD 3-Clause) | None found in a web search on 2026-12-31. Not in a database we could reach | Connects the two players in the [jam trial](../tests/jam/README.md) and the two programs of [playing from two homes](../tests/jam/homes/README.md). Not part of the app |
| miniaudio | 0.11.26 | Public domain, or MIT No Attribution | [CVE-2026-150624](https://vuldb.com/cve/CVE-2026-150624) in its WAV reader, which we leave out of the build | Speaks to the sound card in [playing from two homes](../tests/jam/homes/README.md), because we need its shortest blocks on Windows and Linux. Reads no files there. Not part of the app |
| OpenSSL | 3.5.10 on Windows, Ubuntu 22.04's 3.0 on Linux | Apache 2.0 | None found for 3.5.10, OpenSSL's newest of that series on 2026-12-31. Ubuntu patches its own | Seals the direct connection in [playing from two homes](../tests/jam/homes/README.md), through libdatachannel. Not part of the app |
| LiveKit Flutter kit | 2.16.0 | Apache 2.0 | Not in a database we could reach | Follow "Failing safely" in [call keys](call-keys.md) |
| flutter_webrtc | 1.8.0 | MIT | Not in a database we could reach | See below |
| material_ui | 1.14.0 | BSD 3-Clause | Not in a database we could reach | Flutter's own buttons and menus, now a separate package |
| markdown | 7.4.0 | BSD 3-Clause | None found on pub.dev | Reads the formatting in messages. By the Dart team. Our code picks the rules, so its HTML, images and link definitions stay off |
| qr (Dart) | 4.0.1 | BSD 3-Clause | Not in a database we could reach | Works out the squares of a QR code, for authenticator apps. We draw them. It contacts nobody and needs only `meta` |
| url_launcher | 6.3.3 | BSD 3-Clause | None found on pub.dev | Opens a clicked link in the browser. By the Flutter team. Only `openInBrowser` may call it |
| connectivity_plus_platform_interface | 2.1.0 | BSD 3-Clause | Not in a database we could reach | The Flutter kit already uses it. We name it so that calls start on Linux without NetworkManager |
| dbus (Dart) | 0.8.1 | MPL 2.0 | Not in a database we could reach | Talks to the Linux desktop for push to talk under Wayland. The Flutter kit already uses it |
| ffi (Dart) | 2.2.0 | BSD 3-Clause | Not in a database we could reach | Calls Windows and X11 for push to talk, and Windows to protect a downloaded update. The Flutter kit already uses it |
| flutter_local_notifications_linux | 9.0.0 | BSD 3-Clause | Not in a database we could reach | Shows desktop notifications. Brings in `dbus` (MPL 2.0) |
| flutter_local_notifications_windows | 4.1.0 | BSD 3-Clause | Not in a database we could reach | The same on Windows. Brings in `timezone` (BSD 2-Clause) and `xml` (MIT) |
| WebRTC, prebuilt by webrtc-sdk | m150.7871.10 | BSD 3-Clause, plus the licences of its parts | Not checked yet | Does the media encryption. See below |
| Opus | 1.6.1 | BSD 3-Clause | Not in a database we could reach | In [our build of WebRTC](../app/native/webrtc/README.md) for Windows and Linux, from Chromium's copy. Android and the share part have the copy from March 2025 that comes with their WebRTC. All of them understand each other |
| LiveKit Rust kit | 0.15.0 | Apache 2.0 | None found | Shares screens on Linux under Wayland. The "Share part" workflow checks everything it brings in. See below |
| WebRTC, prebuilt by LiveKit | `webrtc-a6e4448` | BSD 3-Clause, plus the licences of its parts | Not checked yet | In the Rust kit. We check the hash of the download, which the kit's own build doesn't |
| libc (Rust) | 0.2 | MIT or Apache 2.0 | None found | Pipes, and keeping the share part's memory private. The Rust kit already uses it. In the Null9 server: opens a file without waiting, in case it is a pipe. The libraries there already use it. Also the only part of the [gamepad trial](../tests/gamepad/README.md) |
| str0m | 0.26.0 | MIT or Apache 2.0 | None found | Receives the stream from OBS in the share part, on this computer only. LiveKit's kit can't give us frames without decoding them |
| cc | 1.2 | MIT or Apache 2.0 | None found | Builds the C++ files of the share part. LiveKit's kit already uses it. It runs only while building |
| str0m-rust-crypto | 0.7.0 | MIT or Apache 2.0 | None found | The encryption of that connection, from the RustCrypto project's libraries. It is not what keeps a call private. We change it a little, see below |
| rcgen | 0.14.12 | MIT or Apache 2.0 | None found | Makes the certificate for that connection. Uses `ring`, which the Rust kit already brings in. The server's tests use it too, for a made-up [login service](own-login.md) |
| openidconnect | 4.1.1 | MIT | None found | Speaks with the [host's own login service](own-login.md) and checks its tokens, so that we write none of those checks. Without its own HTTP client. Brings in `oauth2` (MIT or Apache 2.0), and the RustCrypto libraries that check signatures |
| hyper, hyper-util, http-body-util | 1.13.1, 0.1.22, 0.1.5 | MIT | None found | Speak HTTP with that login service, over a connection that the server made itself. After a [move](move-server.md), they ask the old machine in the same way. By the makers of axum, which already uses all three |
| tokio-rustls, webpki-roots | 0.26.6, 1.0.12 | MIT or Apache 2.0, CDLA Permissive 2.0 | None found | Encrypt that connection, and the list of companies whose certificates count. `sqlx` already uses `rustls`, `ring` and the list. Only `tokio-rustls` is new |
| socket2 | 0.6 | MIT or Apache 2.0 | None found | On Windows, keeps other programs off the port for OBS. The Rust kit already uses it |
| windows-sys | 0.61.2 | MIT or Apache 2.0 | None found | Microsoft's own list of Windows calls, for the pipes, the port and the memory of the share part. The Rust kit already uses it |
| subtle | 2.6.1 | BSD 3-Clause | None found | Compares the password from OBS in constant time |
| rand (Rust) | 0.9 | MIT or Apache 2.0 | None found | Overwrites old keys in the share part. The Rust kit already uses it |
| age | 1.4.0 | BSD 3-Clause. Brings in Go's own `x/crypto`, `x/sys` and `x/term`, and its author's `edwards25519`, `nistec` and `hpke`, all BSD 3-Clause | See the "tunnel" job of the server package, which asks Go's database for each pull request | Locks the file in which a server [moves](move-server.md). `move.sh` gets the finished program from its releases and checks the SHA-256 that we noted. By Filippo Valsorda, who looked after Go's cryptography |
| OpenMLS | 0.10.0 | MIT | Five in its own changelog, all fixed by this version | [Decision 0002](decisions/0002-call-keys-with-mls.md) |
| openmls_rust_crypto | 0.7.0 | MIT | None found | Brings in `hpke-rs` (MPL 2.0) |
| openmls_basic_credential | 0.7.0 | MIT | None found | Holds the device key |
| openmls_sqlite_storage | 0.4.0 | MIT | None found | Keeps the groups of private messages in a file. By the makers of OpenMLS. Brings in `refinery` (MIT) for changes of its tables |
| rusqlite | 0.41 | MIT | None found | Reads and writes that file. `openmls_sqlite_storage` already uses it |
| SQLCipher | 4.19.0, from `sqlcipher-src` 419.0.6 | BSD 3-Clause style, and SQLite is in the public domain | None found | Seals that file. The package comes from one person, so see [below](#sqlcipher) |
| OpenSSL | 4.1.1, from `openssl-src` | Apache 2.0 | None found | For SQLCipher only, built into the app |
| aead-stream | 0.6.0 | MIT or Apache 2.0 | None found | Seals files for private messages piece by piece, in the STREAM construction. By the RustCrypto project |
| aes-gcm | 0.11 | MIT or Apache 2.0 | None found | The cipher for those pieces. By the RustCrypto project. OpenMLS already uses it |
| base64ct | 1.8 | MIT or Apache 2.0 | None found | Writes device keys inside a private message. By the RustCrypto project. OpenMLS already uses it |
| wasmi | 2.0.6 | MIT or Apache 2.0 | None found | Runs add-ons, in the [extension trial](../tests/extensions/README.md) only. Not part of what we ship. Its two audits are of older versions |
| wat | 1.264.0 | MIT or Apache 2.0 | None found | Turns the add-ons in the tests of that trial from text into WebAssembly. By the Bytecode Alliance. Only the tests use it |
| serde_json | 1 | MIT or Apache 2.0 | None found | Reads and writes what is inside a private message |
| zeroize | 1.9.2 | MIT or Apache 2.0 | None found | Overwrites media keys in memory after use |
| unicode-security | 0.1.4 | MIT or Apache 2.0 | None found | Unicode's list of letters that look alike, to warn about a name that imitates someone verified. Brings in `unicode-script` and `tinyvec`, both under the same licences |
| unicode-normalization | 0.1.26 | MIT or Apache 2.0, and Unicode 3.0 | None found | Turns wide or decorated letters into plain ones for the same check |
| flutter_rust_bridge | 2.13.0 | MIT | None found | Connects the app to the Rust key library |
| flutter_rust_bridge_hooks | 2.13.0 | MIT | Not in a database we could reach | Builds the Rust library as part of the app, with native_toolchain_rust 1.2.0 (MIT). Both run only while building |
| flutter_secure_storage | 11.2.0 | BSD 3-Clause | Not in a database we could reach | Keeps the session, the device key and the list of verified people in the system's key store. Linux needs `libsecret` |
| file_selector | 1.1.0 | BSD 3-Clause | Not in a database we could reach | The system's own windows for opening and saving a file, for sharing themes |
| path | 1.9.1 | BSD 3-Clause | Not in a database we could reach | By the Dart team. Puts the names of folders together for recordings. The Flutter kit already uses it |
| path_provider | 2.1.7 | BSD 3-Clause | Not in a database we could reach | Where the app may keep its settings. The Flutter kit already uses it |
| Atkinson Hyperlegible Next and Mono | From Google Fonts, 2026-12-26 | SIL OFL 1.1 | Not applicable | The app's fonts, shipped with it so that nothing is downloaded |
| OpenDyslexic Regular and Bold | 0.990, from the [author's repository](https://github.com/antijingoist/opendyslexic) at `1824da5c`, 2026-12-31 | SIL OFL 1.1 | Not applicable | For people who prefer it. Shipped unchanged, because its licence reserves the name. A test checks the hashes. Read only when someone chooses it |
| Limelight and Josefin Sans | From Google Fonts, 2026-12-29 | SIL OFL 1.1 | Not applicable | The letters of the old radio. Shipped whole, because their licences reserve the names for unchanged files. Read only when that interface is chosen |
| Baloo 2 | From Google Fonts, 2026-12-29 | SIL OFL 1.1 | Not applicable | The letters of the dive. `scripts/interface_fonts.py` checks its hash and cuts it down to Latin letters, which its licence allows under the same name. Read only when that interface is chosen |
| Grandstander | From Google Fonts, 2026-12-29 | SIL OFL 1.1 | Not applicable | The letters of the campfire. `scripts/interface_fonts.py` checks its hash and cuts it down to Latin letters, which its licence allows under the same name. Read only when that interface is chosen |
| Pixelify Sans | 1.000, from the npm package `@fontsource/pixelify-sans` 6.0.0 | SIL OFL 1.1 | Not applicable | The game's own words in the role-playing game interface. `scripts/interface_fonts.py` checks the hash of the package and makes our file, without the digits. The licence reserves no font name |
| UnifrakturCook | From the npm package `@fontsource/unifrakturcook` 6.0.0 | SIL OFL 1.1 | Not applicable | The name of the paper in the front page interface. The licence reserves the name "UnifrakturCook", and our file is changed, so it is called "Null9 Masthead". The same script makes it |
| Old Standard TT | From the npm package `@fontsource/old-standard-tt` 6.0.1 | SIL OFL 1.1 | Not applicable | The headlines of the front page interface. The licence reserves no font name. The same script makes it |
| Oswald | From the npm package `@fontsource/oswald` 6.0.1 | SIL OFL 1.1 | Not applicable | The front page's own words, and the signs of the arcade hall. The licence reserves no font name. The same script makes it |
| DotGothic16 and Zen Old Mincho | From the npm packages @fontsource/dotgothic16 6.0.1 and @fontsource/zen-old-mincho 6.0.1 | SIL OFL 1.1 | Not applicable | The letters of the power lines. `scripts/interface_fonts.py` checks the hashes of the packages and makes our files. Only European letters, 124 KB in place of 7.6 MB with the Japanese ones, which their licences allow under the same names. Read only when that interface is chosen |
| Chakra Petch | From the npm package `@fontsource/chakra-petch` 6.0.2 | SIL OFL 1.1 | Not applicable | The letters of the starship bridge. The licence reserves no font name. The same script checks the hash of the package and makes our file, 51 KB. Read only when that interface is chosen |
| nvEncodeAPI.h | 12.0, from FFmpeg's nv-codec-headers n12.0.16.1 | MIT | Not applicable | Describes the functions of NVIDIA's driver, for [encoding shares on the graphics card](../app/native/hw_share/README.md). Only a header: nothing of NVIDIA is linked or shipped. The build checks its hash. In the share part |
| WebView2 SDK | 1.0.4443.33, from NuGet | BSD 3-Clause | Not in a database we could reach | Opens the WebView2 that Windows brings, for [YouTube's player](../app/native/youtube/README.md). The build checks its hash. Only its small loader is in the app. WebView2 itself is not shipped, and Windows updates it |
| WebKitGTK | 4.1, the system's own | LGPL 2.1 and BSD 2-Clause | The system updates it | Shows YouTube's player under Linux. Not shipped: a small library of ours loads it only where it is installed, and only when someone watches |
| Grenze and Grenze Gotisch | From Google Fonts, 2026-12-30 | SIL OFL 1.1, no reserved name | Not applicable | The lettering of the [Grim Engine](design/main-screens.md#the-grim-engine), 120 KB for both. Only the letters of European languages and the weights it uses. Loaded once someone opens it. `scripts/interface_fonts.py` checks the hash of the originals and makes our files |
| libva | 2.4 or later, the system's own | MIT | None found | Gives access to AMD's and Intel's encoders under Linux. Not shipped: it is loaded only where it is installed |
| libfido2 | The system's own, `libfido2.so.1` | BSD 2-Clause | Not in a database we could reach | Talks to security keys under Linux. By Yubico, for keys of any maker. Not shipped: it is loaded only where it is installed. OpenSSH brings it to Ubuntu |
| p11-kit or OpenSC | The system's own, `p11-kit-proxy.so` or `opensc-pkcs11.so` | BSD 3-Clause, LGPL 2.1 or later | Not in a database we could reach | Talk to smart cards under Linux, through the standard PKCS #11. Not shipped: they are loaded only where they are installed |
| YubiKit for Android | 3.4.0 | Apache 2.0 | Not in a database we could reach | Talks to security keys and the smart card part of YubiKeys on Android, over USB and NFC. By Yubico, released this month. Only its `android`, `core`, `fido` and `piv` parts. Brings in `slf4j-api` 2.0.20 (MIT) and `jspecify` 1.0.1 (Apache 2.0). Every Android build checks the hashes of YubiKit. Android's own way would have Google fetch a file from each host's server |
| Inno Setup | 6.7.1 | [Its own](https://jrsoftware.org/files/is/license.txt), any use allowed | Not in a database we could reach | Makes the Windows installer. Already on GitHub's build machine |
| Microsoft Visual C++ runtime | The build machine's | Microsoft's, may be shipped with apps built by Visual Studio | Not checked yet | Three files that the Windows app needs and a new Windows lacks |
| minisign-verify | 0.3.2 | MIT | None found | Checks who signed an update, in the app. By the author of minisign, and brings in nothing else |
| crypto | 3.0.8 | BSD 3-Clause | Not in a database we could reach | By the Dart team. Checks the hash of an update, and makes the hash that a security key signs under Linux or a smart card signs on any system |
| minisign | 0.11 or newer | ISC | Not in a database we could reach | On the owner's computer, and on GitHub's for test versions. [Signs releases](releasing.md) |
| minisign, in the update helper | 0.12 | ISC | Not in a database we could reach | Checks who signed an update of the server. Its own ready-made program, with a fixed hash. Only for hosts who turn on [updates from the app](self-hosting.md#update-from-the-app) |
| minisign, in `install.sh` | 0.12 | ISC | Not in a database we could reach | The same file with the same hash, for [setting up a server](self-hosting.md#set-it-up-with-one-command). It is deleted once the server's signature was checked |
| jq, in the update helper | 1.8.1 | MIT | Not in a database we could reach | Reads the list of versions there, and the signed list after its signature was checked. Its own ready-made program, with a fixed hash |
| Docker's command-line image, for the update helper | 29, by hash | Apache 2.0 | Not in a database we could reach | What the helper is built on. It gives orders to the Docker that is already on the machine |
| Ghostunnel | 1.12.1, its own image by hash | Apache 2.0 | None found for it and the 68 Go modules it names, 2026-12-30. `govulncheck` looks again on every change and every week | The tunnel between a server and [its spare](spare-server.md). Runs only for hosts who add one. Its programs and Go's own library do the encryption, and we only give it the keys to accept. The image also has Alpine's shell, whose `nc` carries the bytes from the private address to it |
| apksigner | 31.0.2 or newer | Apache 2.0 | Not in a database we could reach | On the owner's computer, and on GitHub's for test versions. Signs the Android app, and [the F-Droid list](decisions/0031-fdroid-list-for-test-versions.md) |
| aapt | Ubuntu's own, 14 or newer | Apache 2.0 | Not in a database we could reach | On GitHub's computer only. Reads from the Android app what the F-Droid list says about it |
| `actions/deploy-pages` | 5.0.1, by hash | MIT | Not in a database we could reach | By GitHub. Puts that list on GitHub Pages, in a job without a key |
| DeepFilterNet3, low delay | Commit `7b14b89` | MIT or Apache 2.0, code and model | None found | Takes noise out of the microphone. The build downloads the model and checks its hash. We ship our own small version of its loader, made from the MIT one, because the original needs old versions of tract with known problems |
| tract-onnx, tract-pulse | 0.23.12 | MIT or Apache 2.0 | None found | Run that model on the processor. The "Voice cleaner" workflow checks everything they bring in |
| tract-tflite | 0.23.12 | MIT or Apache 2.0 | None found | Runs the models below. From the same project as tract-onnx. The "Camera background" workflow checks everything it brings in |
| MediaPipe selfie segmentation | Two models, version 1, float16 | Apache 2.0 | Not in a database we could reach | By Google. Finds the person in a picture of a camera, on the computer itself. The app has only the wide one, the [blur trial](../tests/blur/README.md) both. The build downloads them and checks their hashes |
| OpenCV (Python) | 5.1.0.95, `opencv-python-headless` | Apache 2.0. Its package brings in FFmpeg (LGPL 2.1) | None found on PyPI | Reads and changes the test pictures of the blur trial, on a developer's computer and in its checks. Not part of what we ship |
| symphonia | 0.6.1 | MPL 2.0 | None found | Reads the WAV, OGG Vorbis and MP3 files that people add to their soundboard. All of its parts forbid unsafe Rust, so a damaged file can't break memory. Used unchanged, with only these formats. The "Soundboard" workflow checks it |
| windows | 0.101.0 | MIT or Apache 2.0 | None found | By Microsoft. Lets the app use the voices of Windows, which turn text into sound on the device. Brings in only its own parts, all from the same project. The "Speech" workflow checks it. Also the only part of the [trial of apps that never show](../tests/never_show/README.md) |
| alacritty_terminal | 0.26.0 | Apache 2.0 | None found | Works out the screen of a [shared terminal](shared-terminal.md), and starts the shell, in a [program of its own](../app/terminal_part/README.md). By the Alacritty project, released in April 2026. Its clipboard is off. Brings in about 40 crates under MIT, Apache 2.0 or Unicode 3.0. The "Terminal part" workflow checks it |
| cargo-fuzz, libfuzzer-sys | 0.13.2, 0.4.13 | MIT or Apache 2.0, and NCSA for LLVM's libFuzzer in it | None found | Looks for messages that break the reader of shared terminals. By the Rust fuzzing group. Only for that test, so nothing of it is in the app |
| polling | 3.12 | MIT or Apache 2.0 | None found | Waits for the shell and the app at once. alacritty_terminal already uses it, and takes nothing else |
| unicode-width | 0.2 | MIT or Apache 2.0 | None found | Says which characters are marks on another one and which take two columns, for a shared terminal. Also in the app, which checks with it what others send. alacritty_terminal already uses it |
| Flite, with its voice "slt" | Commit `6c9f20d` | Like BSD, with [a few notices](../app/licenses/flite.txt) | Not in a database we could reach | The voice on Linux, which has none of its own that every system has. The build downloads the source, checks its hash and compiles only what we need, unchanged. The GPL files in it are for a build system that we don't use. eSpeak NG and Piper are under the GPL, so we can't build them in. The [security model](security-model.md#speech) says how we keep odd text away from it |
| Tesseract | 5.5.6 | Apache 2.0 | None found for this version. Those of 2026 need a damaged file with the data of a language, and we only have our own | Reads the words in pictures, in a [locked program of its own](../app/words_part/README.md) on Windows and Linux. The build checks the hash of its source, and leaves out downloads, archives, its old engine and its windows. [The trial](https://github.com/Sinoffate/null9/issues/846) says why not ocrs: it was several times slower, took more memory and knows no accents |
| Tesseract's data for 10 languages | `tessdata_fast` at `8816944` | Apache 2.0 | Not applicable | English, Chinese (simplified), French, German, Italian, Japanese, Korean, Portuguese, Russian and Spanish, 25 MB, about 11 MB in the download. Built into that program after a check of each hash |
| Leptonica | Commit `0597961`, of 2026-12-30 | BSD 2-Clause | None found after that commit. The release 1.87.0 has CVE-2026-137063 and CVE-2026-112213 | Prepares the picture for Tesseract. A commit, because the newest release lacks a year of [fixes for its memory](../app/words_part/README.md#why-this-leptonica). Built without anything that reads or writes files with pictures |
| seccompiler | 0.5.0 | Apache 2.0 or BSD 3-Clause | None found | Locks that program in on Linux. By the rust-vmm project. The [extension trial](../tests/extensions/README.md) uses it for the same |
| unicode-normalization | 0.1.26 | MIT or Apache 2.0, and Unicode 3.0 | None found | Takes the accents off letters for that voice. The call keys already use it |
| cc | 1.16 | MIT or Apache 2.0 | None found | Compiles Flite, and our side of Tesseract. It runs only while building |
| flacenc | 0.5.1 | Apache 2.0 | None found | Writes recordings of calls as FLAC. It is all Rust. Vorbis would need a C library, MP3 one under the LGPL, and a file with Opus in it is played by fewer apps. Speech takes 30 to 90 MB for each hour. The "Call recorder" workflow checks it |
| opusic-sys | 0.7.9 | BSD 3-Clause | None found | Records and plays voice messages, on every system. It builds the unchanged C code of Opus 1.6.1, which comes with it. WebRTC has Opus inside, but gives no access to it. Our own code around it is small. The "Voice messages" workflow checks it |
| ogg | 0.9.2 | BSD 3-Clause | None found | Reads and writes the container of voice messages. It is all Rust, so a damaged file can't break memory. Brings in only `byteorder` (MIT or Unlicense) |
| fs4 | 1.1.1 | MIT or Apache 2.0 | None found | Says how much room a disk has, before a recording starts |
| realfft | 3.5.0 | MIT | None found | Splits sound into frequencies for the model |
| flate2, sha2, tar | 1.1, 0.11, 0.4 | MIT or Apache 2.0 | None found | Unpack and check the model and the sources of Flite, Tesseract and Leptonica. They run only while building |
| argon2 | 0.6.0 | MIT or Apache 2.0 | None found | Password hashing |
| totp-rs | 6.0.0 | MIT | None found | Checks codes from authenticator apps, on the server. Brings in `base32` (MIT or Apache 2.0) and `constant_time_eq` (CC0, MIT-0 or Apache 2.0) |
| webauthn-rs | 0.6.3 | MPL 2.0 | None found | Checks security keys at sign-in, on the server. By the Kanidm project, which released it this month. Used unchanged. Brings in four more MPL 2.0 crates of theirs, about 35 others under licences we allow, and no C code. |
| p256, p384, rsa | 0.14.0, 0.14.0, 0.10.0 | MIT or Apache 2.0 | None found | Check the signatures of certificates at sign-in, on the server. By the RustCrypto project. `webauthn-rs` already uses all three |
| chacha20poly1305 | 0.11.0 | MIT or Apache 2.0 | None found | Encrypts the keys of those apps in the database. By the RustCrypto project. OpenMLS already uses it |
| sqlx | 0.9.1 | MIT or Apache 2.0 | None found | Old problem fixed in 0.8.1 |
| axum | 0.8.9 | MIT | None found | |
| hyper, hyper-util, http-body-util | 1.13.1, 0.1.22, 0.1.5 | MIT | None found | Speak HTTP with the [host's own AI](own-ai.md), over a connection that the server made itself to the address it checked, and with Steam for [news of games](security-model.md#news-of-games). By the makers of axum, which already uses all three |
| tokio-rustls, webpki-roots | 0.26.6, 1.0.12 | MIT or Apache 2.0, CDLA Permissive 2.0 | None found | Encrypt those connections, and the list of companies whose certificates count. Both by the Rustls project. `sqlx` already uses `rustls`, `ring` and the list. Only `tokio-rustls` is new |
| rustix | 1.1.7 | Apache 2.0, with or without the LLVM exception, or MIT | None found | Asks the system how full a disk is, on the server. Rust itself can't, and we allow no unsafe code of our own. Brings in `linux-raw-sys`, under the same licences |
| unicode-properties | 0.1.5 | MIT or Apache 2.0, and Unicode 3.0 | None found | Says what kind of character something is, to refuse invisible and control characters in names and messages and to take them out of the AI's answers and the titles of game news. By the unicode-rs project, like `unicode-security` |
| emojis | 0.9.1 | MIT or Apache 2.0, and Unicode 3.0 | None found | The list of standard emoji, to check reactions. Brings in `phf` (MIT) and `siphasher` (MIT or Apache 2.0) |

`cargo audit` on OpenMLS with its RustCrypto provider covered 173 packages. It found no
vulnerabilities and one warning: `proc-macro-error2` is no longer maintained. We don't use
it. `Cargo.lock` lists it because the authors of a library below OpenMLS need it for their
proofs, and no build of ours includes it. The "Call keys" workflow fails if one ever does.

## Must be fixed before a release

- **WebRTC's known problems.** Match the prebuilt version against Chrome's security
  fixes, and decide how quickly we can follow them.
- **Frames the media server adds.** The WebRTC source lets a few fixed blank frames skip
  decryption and drops any others. Confirm that the prebuilt library does the same.
- **Unchecked download.** `flutter_webrtc` downloads a ready-made WebRTC library without
  checking its hash. Our own [app builds](../.github/workflows/app-builds.yml) use
  [our build of it](../app/native/webrtc/README.md) on Windows and Linux, and check its hash. A
  build on your own machine still doesn't, unless you download ours from its release, check it
  against `built.json` and point `FLUTTER_WEBRTC_LIBWEBRTC_DIR` at the unpacked folder.
- **Our fixes to `flutter_webrtc`.** Version 1.8.0 can crash when a received track goes
  away ([#183](https://github.com/Sinoffate/null9/issues/183),
  [#199](https://github.com/Sinoffate/null9/issues/199)) or, on Linux, when the app stops
  showing a stream or camera, and freeze when a microphone closes while another one
  records. The Windows and Linux builds compile
  changed copies of some of its files, which
  [fix_flutter_webrtc.cmake](../app/native/fix_flutter_webrtc.cmake) makes. The same file
  sets how long to wait for [lost voice](voice-settings.md#sending-lost-voice-again),
  adds a track for [the sound of a share](watch-keys.md#the-sound-of-a-share), and hands the
  sound of a track to a [recording](call-keys.md#recording-a-call). On Windows
  it also handles [HDR screens](../app/native/hdr_share/README.md), keeps
  [other programs loud](voice-settings.md#other-programs-during-a-call), and
  [shows video with the graphics card](../app/native/hw_show/README.md). The builds stop
  when a new version changes those files. Then check whether each fix is still needed.
- **Our changes to the LiveKit Rust kit.** Encryption is attached before anything can be
  sent, sound has keys of its own, only Opus is offered for it, and all its packets have
  the same size. The
  [patch](../app/share_part/patches/livekit-0.15.0.patch) fits only this version. With a
  new one, check whether it is still needed, and run the tests in `app/share_part`.
- **Our change to `webrtc-sys`.** This part of the LiveKit Rust kit holds WebRTC. The
  [patch](../app/share_part/patches/webrtc-sys-0.4.2.patch) puts
  [two steps of ours](../app/native/av1_frames/README.md) around the encryption, without which
  encrypted AV1 gives no picture. The same steps are in
  [our build of the media library](../app/native/webrtc/README.md). Check whether they are still
  needed when WebRTC or LiveKit can encrypt AV1 themselves.
  The same patch, and [one of `libwebrtc`](../app/share_part/patches/libwebrtc-0.5.2.patch) above
  it, take a picture that is encoded already in
  [two sizes](../app/share_part/README.md#two-sizes). Check whether LiveKit's kit can do that
  itself. [Our patch to the kit](../app/share_part/patches/livekit-0.15.0.patch) also keeps the two
  sizes of AV1 in streams of their own.
- **Our change to `str0m-rust-crypto`.** It would bring in one more crypto library in C, only to
  make a certificate. The
  [patch](../app/share_part/patches/str0m-rust-crypto-0.7.0.patch) leaves that out, and the
  share part makes the certificate itself with `rcgen`.
- **Our change to one file of WebRTC.** `shared_screencast_stream.cc` takes shared screens from the desktop under
  Wayland. The share part builds it with [our patch](../app/share_part/patches/screencast.patch), because a hidden mouse
  stayed in the picture, and red and blue were swapped in it. The rest comes from WebRTC's library as before, so the
  file must be from the same WebRTC version. It is under WebRTC's BSD licence, which the app shows already.
  The patches of `webrtc-sys` and `libwebrtc` also give us the mouse's place from there, for the
  [zoom](../app/share_part/README.md#the-zoom).
- **New versions for the share part.** Dependabot can't follow them, so
  [look by hand](../app/share_part/README.md#look-for-new-versions).
- **New versions of Tesseract and Leptonica.** Dependabot doesn't follow them, so
  [look by hand](../app/words_part/README.md#look-for-new-versions).
- **`audioswitch` against its source.** Android's sound switching library comes from
  JitPack, which builds it from GitHub. Every Android build refuses any copy but the one
  JitPack served on 2026-12-26. Nobody has compared that copy with its source code yet.
- **Continuous checks.** Run `cargo audit` or `cargo deny` on every pull request, once
  there is Rust code. Also follow
  [OpenMLS's own advisories](https://github.com/openmls/openmls/security/advisories),
  which those tools miss.

## Licences

Everything above can be used in a project under any licence we are likely to choose.
The fonts may be shipped with the app but not sold alone.
Both copies of WebRTC contain FFmpeg, which reads H.264 and is under the LGPL 2.1. It asks
that people can put another version in its place, which our public source code and build
steps are for. [Our own build of WebRTC](../app/native/webrtc/README.md) has the same parts in
it, without H.265.
Apache 2.0, BSD and MIT ask us to ship their notices with the app. MPL 2.0 also asks us
to publish any changes to its own files.

The app shows the notices under **Settings > Updates > Licences of the parts in Null9**.
Flutter collects those of the Dart packages. `scripts/rust_notices.py` collects those of the
Rust code, from each `Cargo.lock` and Rust's standard library, into `app/licenses/rust.txt`.
Run it after changing a crate or the Rust version. A check fails if you forget. It stops at a
crate that comes without its licence, and says what to do.

`app/licenses/webrtc.txt` has the notices of WebRTC and the parts inside it. We collected them
by hand, because WebRTC's own tool for this needs its whole source code. A test fails when the
app gets another WebRTC version. Then:

1. Look for new parts. The Linux library in the
   [webrtc-build release](https://github.com/webrtc-sdk/webrtc-build/releases) still has its
   function names (`nm -C libwebrtc.so`). WebRTC's `tools_webrtc/libs/generate_licenses.py`
   names each part and its licence file.
2. Take the licence texts at the commits that WebRTC's `DEPS` names, and update the version
   and FFmpeg's commit in the file.
3. Update the address and the hash in `scripts/opus_notice.sh`. Opus 1.6.1 has the same text.

The notices of Opus and `seccompiler` are not in the repository, because the owner wants to keep
their texts out. `scripts/opus_notice.sh` downloads them, checks their hashes and puts them into the app.
After an update of `seccompiler`, update its address and hash there, and the hash in
`scripts/rust_notices.py`. The builds on
GitHub run it. Run it yourself before giving anyone a build of your own, and don't commit the
change.

The builds for Windows and Linux include FFmpeg, under the LGPL 2.1 or later. Its licence also
asks us to give people its source code.

## SQLCipher

`sqlcipher-src` holds SQLCipher in one large C file, and is one person's package. On 2026-12-30 we made
that file from the makers' own release and compared: `sqlite3.h` and `sqlite3ext.h` are the same, and `sqlcipher.c`
differs in one line, which matters only for browsers and is described in the package. `Cargo.lock` holds the package's hash, so
only a new version has to be compared again:

```sh
git clone --depth 1 --branch v4.19.0 https://github.com/sqlcipher/sqlcipher
mkdir build && cd build
../sqlcipher/configure --with-tempstore=yes && make sqlite3.c
diff sqlite3.c ~/.cargo/registry/src/*/sqlcipher-src-*/sqlcipher/sqlcipher.c
```

- The package also has libtomcrypt from 2018. Only builds for browsers use it. Ours use OpenSSL.
- `cargo deny` leaves out what only runs while building, and counts these two packages as that. Their
  licences were read by hand. `scripts/rust_notices.py` names both, so that the app shows their notices.
