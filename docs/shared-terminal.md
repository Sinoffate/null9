# Sharing a terminal

How someone can show a terminal to the people in a call as real text, while nobody can type into it and nothing that a program prints can harm those who watch. This is the security
design for "Share a terminal" in the [plan for chat and hosting](plans/chat-and-hosting.md).
**It is built, and off** unless someone turns on what comes after 0.5.0, in the settings of a test version. The parts are [the program of its own](#a-program-of-its-own) in [app/terminal_part](../app/terminal_part/README.md), the [server's half](#on-the-server), and the app's in `app/lib/terminal/`. A [trial](https://github.com/Sinoffate/null9/issues/618#issuecomment-8223067321) on Linux and Windows tried its parts, and this design follows what it found. It builds on [watch keys](watch-keys.md), so read those first.

## The idea

A terminal is a dangerous thing to pass on. What a program prints is not only text: it also has **control sequences**, which can set the clipboard, ask for it, change the window title, hide text, or make the
terminal send an answer as if someone had typed it. Terminals have had many holes there.

So the viewers never get what the program printed:

- **A small program on the sharer's side reads it** and works out the screen: rows of characters with colors. The sharer's own window shows the same rows.
- **Viewers get that finished screen,** as a small table. Their app draws it. It has no code that understands a control sequence, so there is nothing to filter and nothing to forget.
- **There is no way back.** No message from a viewer to the terminal exists, in the app, on the server or in the format.

We looked at sending what the program prints, and having each viewer drop the harmful parts. A list of what to drop has to be right on every platform and for every new sequence. We also looked at a normal
share of the window. That works today, but nobody can copy or enlarge the text, and it needs far more upload.

## The terminal of the person who shares

- **Always a new one,** started by Null9 and shown in a window of its own. Null9 has no code to look into a terminal that is open already.
- It runs as the person, with the rights they have, and never asks for more. If Null9 itself runs as an administrator, it refuses.
- **It gets nothing of Null9's:** no open files or connections, and none of the variables that begin with `NULL9_`. What the shell gets is the person's normal environment. [The program between](#a-program-of-its-own) takes care of that.
- **Only this window's keyboard** reaches it. Pasting several lines asks first, and control characters are taken out of what is pasted. Nothing in the app can put text into it: no message, link, theme or other window.
- **Answers to programs** are limited to what they need to run: the position of the cursor, the size, and which kind of terminal it is. The clipboard, in both directions, the window title, links, pictures, and notifications are off. The library hands these wishes over as events:
  - `PtyWrite` has a finished text. Our list compares it with the few forms we allow, and drops the rest.
  - `ColorRequest`, `TextAreaSizeRequest` and `ClipboardLoad` would write into the shell as well. They are always dropped, like any kind that a new version adds.
  - Events are never logged, because they can hold what was on the screen.
- **When the window or Null9 closes,** the shell and what it started get the system's normal sign for a closed terminal. On Windows, a job object then ends all of them. On Linux, the shell is ended by force after 2 seconds, because one that ignores the sign goes on otherwise. That goes through a handle that the system keeps for this one process (`pidfd`), never through its number, which another program may have by then. On Linux, a second small process of the terminal's program does this. It only waits until the first one is gone. So it works for whichever of the app and the program is killed, and the app needs no part in it.
  A program that left the terminal on purpose goes on there, as with any terminal. Nothing that it prints reaches anyone.

### A program of its own

The terminal doesn't run inside the app, but in a small program that the app starts for each one. In the trial, a program in the shell could fill the memory through the library, with a window title that never ends, for example. The library has no limit for that, and it ends the whole process if
changing the size fails. Inside the app, that would end the call.

- **It never gets a key, a token or a connection.** It gets key presses and the size from the app, and gives back finished rows. The app seals and sends them.
- **The app doesn't trust it.** It reads the rows with the same code and limits as [a viewer's app](#what-the-viewers-app-does).
- **It starts clean:** the app removes the `NULL9_` variables, and the program closes every file and connection it was given before it starts the shell. The only exceptions are its own pipes to the app, and the shell never gets those. In the trial, both reached the shell otherwise.
- **It has a limit of 256 MB,** for itself and not for what runs in the shell. So the limit is set after the shell has started. On Windows, what a program starts inherits its job objects. So the program joins the one that ends everything before it starts the shell, and the one with the limit after that. Beyond it, the terminal ends, and the call goes on.
- **On Windows it loads libraries only from the system's folder.** `alacritty_terminal` looks for `conpty.dll`, and took one from any folder in `PATH`.
- It isn't shut off from the person's files, because their shell needs those.

**Building blocks:** [alacritty_terminal](https://crates.io/crates/alacritty_terminal) 0.26 (Apache 2.0, April 2026) works out the screen, and also starts and ends the shell on Linux and Windows. So `portable-pty`, whose last release is from February 2025, isn't needed.
Its setting for the clipboard has to be turned off, because by default programs may set it. `cargo deny` found nothing against it.

## Showing it

1. "Share a terminal" opens the window. **Nothing is sent yet.** The person can move to a folder and clear up first.
2. They press "Show it to the call". The app says: "Everyone in the call sees all that this terminal prints from now on, also passwords and keys that a program shows. They can copy it." The answer counts only for the call that they were asked in. If they leave it, or a moderator moves them, before the first picture goes out, the question is taken back and nothing is sent.
3. While it is live, the window has a wide colored edge with "Live: 3 people watch", and the call shows who shares a terminal. The app draws the edge outside the terminal, where no program can.
4. **Pause** stops it with one press or a key of the person's choice. Viewers see "Paused" over the last picture.
5. **Going on is never blind.** What came during the pause may still be on the screen. So the window shows exactly what the others are about to see, all of it at once and smaller if it has to be, and asks: "Show this", or "Start with an empty screen". If anything on the screen changes before they answer, they are asked again with the new picture. Lines that went by during the pause are never sent.
   - **Text under a program that uses the whole screen** can't be shown before that program ends. If one was running when the person said "Show this", the end of it is a pause too, and they are asked again. Text from the pause would come back otherwise.
   - **On Windows,** the system keeps a screen of its own, which we can't empty. After "Start with an empty screen", it may draw the old text again when the size changes or a program gives the whole screen back. So both are a pause too. The app changes the size only with the window, never for a note or a question of its own.
   - **Windows doesn't always say that it draws old text again.** Windows 10 and Server 2022 never do, and no version does for programs that use the older functions of Windows. So the program remembers the rows from a pause, and when Windows draws rows from the top again, one of those makes it a pause.
6. **During a pause, nothing of the screen goes out, for any reason:** not for a new viewer, not for one who comes back, not after a change of the group, and not every few seconds. Someone who starts to watch then sees only "Paused". The whole screen follows once the person who shares has answered.

- What was typed shows only if the terminal prints it. A password typed without an echo changes nothing on the screen, so nothing is sent.
- The app doesn't guess what is secret. It would miss some, and people would rely on it.
- [Streamer mode](security-model.md#streamer-mode) leaves the terminal as it is, because the person chose to show it.

## Who can watch

- **A group of its own,** made as for a [share](watch-keys.md#the-watch-group): the sharer makes it, is the only one to change it, and everyone who can read is on the viewers list. The sharer can take someone out.
- **Only devices in the call.** The sharer's app lets in a device only if the call's group has it with the same name and key. Unlike a shared screen, it can't be watched from outside the call. Whoever leaves the call, or is taken out, is out here too.
- **Permission:** `share_screen`, as for a screen. No new one. Someone who loses it stops being live.
- [Guests](guests.md) in the call can watch, over an address of their own. They can't share one. One device shows one terminal, besides a screen if it likes.

## How it is sealed

- **As messages of that MLS group,** which OpenMLS encrypts and signs with the sharer's device key. The library takes care of keys, nonces and repeats. We add no cipher of our own. The signature also means that another viewer
  can't fake the terminal, not even together with the server.
- The part of the message that is checked but not encrypted holds `null9 terminal v1` and the id of the group. A viewer's app takes nothing else in this group, and a group for a terminal is never used for a picture or a sound.
- A viewer's app takes messages only from the first member, the one who shares.
- **The server passes them on** and can't read them. It keeps none, not even for someone who comes later, and logs none.
- **A lost message** does no harm, because the library goes on with the next. But after more than 1,000 in a row, about 100 seconds, it can open nothing more until the group changes. So a viewer's app that could open nothing for 10 seconds while messages come joins the group anew.
- **After each change of the group,** the sharer sends a whole screen, and once more 5 seconds later for those who got the change late. [Never during a pause](#showing-it). A viewer's app keeps messages that came before their change for 2 seconds. It keeps no old keys for those that came too late.
- **A connection of its own,** not the one for live updates. The messages that change the keys of a call go there, and a program that prints a lot must not hold those up.

## On the server

`server/src/terminals.rs` passes the messages on, and `server/src/keys/watch.rs` decides who gets them.
[Call key messages](call-key-messages.md#sharing-a-terminal) and the
[server's interface](server-api.md#the-connection-of-a-terminal) have the details.

- It checks each message from the outside: a sealed MLS message for this group, from the
  connection of the device that shares, and for the newest epoch. It can't check the rest.
- A device gets a message only while it is in the group and may watch. Its connection closes in the
  moment it loses its place, before the sharer has changed the keys.
- A sharer who sends more than 50 KB a second for long is slowed down. A slow viewer misses
  messages, so nobody holds up the others.
- With a detailed log of everything, the library for WebSockets would log whole messages. So it stays
  quiet even then.

## What is sent

| Part | Limits |
| --- | --- |
| The size | 20 to 300 columns, 5 to 100 rows |
| Changed rows: characters, colors, bold, underlined, reversed | A character is one visible sign, with at most 4 marks on it. Hidden text, and text in exactly the color behind it, goes out as spaces |
| The place of the cursor, and whether it shows | Inside the screen |
| Lines that left at the top, numbered | The last 2,000 on the viewer's side |
| A number that goes up | A gap means that something is missing |

- **At most 10 times a second,** and only the newest state. A change goes out at once if nothing did for a tenth of a second. A program that prints a million lines costs no more than one that fills the screen. When it goes too fast, lines at the top are left out, and the viewer sees "Lines are missing here". On average 30 KB a second, with short peaks.
- **A whole screen,** except [during a pause](#showing-it), goes out when someone starts to watch, and every 5 seconds while something changes. So a viewer who missed something waits for the next one, and never has to ask.
- **Someone who comes later** gets the current screen, or "Paused". Not the lines before, and not what came before they were in the group.
- **Lengths say something.** The size of a message could show how much was typed, and compressing it could give away more. So messages are not compressed, and are filled up to 1, 4, 8, 16 or 60 KB.
- **No message is larger than 60 KB,** before sealing adds up to 1 KB. A large screen with a color of its own for each character would need 361 KB. Then the sharer's side takes fewer colors, then none and no marks, and at last leaves out rows, until it fits. After each step it looks again for text that now has the color behind it, and sends spaces for it. The window of the person who shares says so.

## What the viewer's app does

- It checks every value against the limits above and drops the whole message if one is wrong. After three in a row it closes the terminal and says so.
- **It drops invisible and misleading characters:** control characters, those that turn the direction of the text, and other invisible ones. So what someone copies is what they saw, except for text in almost the same color as what is behind it.
- Text is never a link, and never a mention. Copying takes plain text only.
- **It stands in a frame with the name of the person who shares,** and never full screen without it. A program could draw something that looks like a question from Null9. There is no place to type anything, and the frame stays.
- Nothing is saved. When the share ends, the text goes. [Recordings of a call](call-keys.md#recording-a-call) hold sound only.
- The code that reads messages is safe Rust or Dart, and gets tested with random input.

## What this does not stop

- **Showing a secret by accident.** What was live was seen, and could be copied. The app says so if someone pauses or stops within 10 seconds of something new, and advises to change that password or key.
- **A changed app** can keep everything it was shown.
- **The server sees** who shows a terminal, who watches, when something changes, to a tenth of a second, and roughly how much. While someone types, the rhythm can say a little about what. It can hold messages back or end the share.
- **Commands copied from a stranger's terminal** are as risky as from a website.
- **Whoever runs a harmful program in the terminal** is harmed as in any other. This only protects those who watch.

## How it is tested

The [trial](https://github.com/Sinoffate/null9/issues/618#issuecomment-8223067321) found that voice keeps its targets beside a terminal that prints as fast as it can, with 10 viewers on the same machine, and that 31 harmful sequences gave viewers nothing but rows of characters.
It didn't try the real app, the program of its own, a change of keys in the call meanwhile, or longer runs. Those were tried on 31 December 2026, on one Linux machine with 4 cores that ran everything:

| | Alone | Beside 10 minutes of printing, with 4 viewers |
| --- | --- | --- |
| Voice, delay in the middle and at 95% | 105 and 114 ms | 109 to 115 and 128 to 137 ms |
| Voice, longest gap | 0 ms | 0 ms |
| New keys for everyone when someone leaves the call, in the middle and the longest | 61 and 66 ms | 66 and 100 ms |

Each viewer got 8.7 pictures and 10 KB a second, and the app's memory stopped growing within two minutes. After 5 minutes without a connection, a viewer had the picture back in 6 seconds. **Windows 10 and 11 were not tried yet,** only Windows Server.

`app/integration_test/terminal_test.dart` has 1, 5, 6, 9 and 14 with a real shell and server, and `terminal_window_test.dart` the app's own screens. The rest is in the tests of `app/terminal_part`, `call-keys`, `server` and `app/test/terminal`. For 10, only the server has a test. The app writes nothing about terminals to its log.

1. A program that prints as fast as it can for 10 minutes. The voice keeps its targets for delay and gaps, and a change of keys in the call takes no longer.
2. Known harmful sequences, from the tests of other terminals: the sharer's clipboard and title stay as they are, no answer gets typed into the shell but the ones allowed, and viewers get only rows of characters. Each kind of event of the library is tried by name.
3. Random and cut-off messages to the viewer's reader, and values over each limit: no crash, no memory without end.
4. A changed viewer sends every kind of message there is. The shell gets no byte. The same for a changed server.
5. Text printed during a pause is in no message, for both answers, and with a program that uses the whole screen. During that pause, someone starts to watch, a viewer closes the share and opens it again, and the keys of the group change. All of them see only "Paused".
6. Someone taken out of the call or the group can't decrypt the next message. Someone who comes late can't decrypt an earlier one.
7. A message from another viewer, from another group, and one sent twice are all refused.
8. The shell has no open file, connection or `NULL9_` variable of the app, on both systems.
9. The app is killed, and the program of the terminal is killed. The share ends for everyone, and the shell is gone, also one that ignores the sign. In the second case the call goes on.
10. The log files of the app and the server hold none of the text.
11. Titles without end, saved titles and piled-up marks fill the memory of the terminal's program only. A program in the shell that needs much memory itself still works.
12. A `conpty.dll` in a folder of `PATH` and in the current folder is not loaded.
13. The terminal's program sends every kind of broken and oversized answer to the app. The app drops them, as a viewer's app does.
14. A viewer loses the connection for 5 minutes, and messages arrive before and after a change of the group. The picture is back within 10 seconds, without a message from an old group being opened later.
