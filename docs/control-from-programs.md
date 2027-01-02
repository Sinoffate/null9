# Controlling Null9 from other programs

A script, a button box or a macro program on your computer can press a few buttons of Null9. This is for
Windows and Linux. Android has nothing like it.

**It does not protect you from a bad program.** A bad program on your computer can press keys and use Null9
as you do, with or without this. The list in Null9 shows you what each program did, and lets you take one
out. [The security model](security-model.md#programs-that-control-null9) says more.

It is not in a release yet. In a test version, turn on "Try what comes after 0.5.0" on the page "Updates".

## Letting a program in

1. Open the settings of Null9, then "Control pad", and turn on "Programs on this computer".
2. Press "Add a program" and give it a name. The name is only for you.
3. Null9 shows the key of this program once. Copy it.
4. Save the key in a file that only you can open, as below.

On Linux, paste the key after this command, press Enter, and then Ctrl+D:

```sh
(umask 077; cat > ~/.null9-box)
```

On Windows, do it in PowerShell, and paste the key when it asks. Other people who use the computer can't
open your own folder:

```powershell
Read-Host "Key" | Set-Content "$HOME\null9-box.txt"
```

Keep the file in your own folder. On Windows, `null9` doesn't check whether others can read a file somewhere else.

Give each program a key of its own. Then you see which one did something, and can take out one alone.

**Never write the key into the command itself.** Other people on the computer can read the commands that run,
and a console remembers what you typed. That is why `null9` takes only the name of a file.

## The commands

| Command | What it does | Its switch |
| --- | --- | --- |
| `null9 mute` | Mutes you | "Mute, deafen and leave" |
| `null9 deafen` | Deafens you | "Mute, deafen and leave" |
| `null9 undeafen` | You hear the others again, and stay muted without "Unmute me" | "Mute, deafen and leave" |
| `null9 leave` | Leaves the call | "Mute, deafen and leave" |
| `null9 join "Workshop"` | Joins a voice channel, muted | "Join a channel, muted" |
| `null9 sound "Drum roll"` | Plays a sound of your soundboard | "Play and stop sounds", off at first |
| `null9 sound stop` | Stops it | "Play and stop sounds", off at first |
| `null9 cover` | Covers what you share or stream with the pause card | "Cover what you share with the pause card" |
| `null9 unmute` | Unmutes you | "Unmute me", off at first |
| `null9 join-open "Workshop"` | Joins with an open microphone | "Join with an open microphone", off at first |
| `null9 uncover` | Viewers see your screen again | "Take the pause card away", off at first |
| `null9 state` | Says `no-call`, `in-call` or `in-call muted`, with `covered` at the end while viewers don't see your screen | None |

Every command needs the key: `null9 --key-file FILE mute`. The variable `NULL9_KEY_FILE` can name the file
instead, and `--key-file -` reads the key from the input.

The answer is one word, and a script can also go by the exit code:

| Answer | Exit code | Meaning |
| --- | --- | --- |
| `done` | 0 | It is done, or was so already |
| `refused` | 1 | Null9 did not do it |
| None, with a message as an error | 2 | The command is wrong, Null9 does not run, or the switch is off |

- **Every refusal looks the same to the program,** so that it can't find out which channels there are. Null9
  tells you the reason, in the list of programs.
- **A channel has to be one that you can join,** on the server that is open in Null9, or on any other if that
  one has none of this name. If two have the name, Null9 refuses.
- **A mute by a moderator stays,** and so does everything else that you may not do yourself.
- **`cover` says `done` only once viewers see nothing of your screen.** If that takes longer than 2 seconds, it says `refused`, and the
  card may still come. Null9 shows when it is there.
- **Both need something you share,** and not a stream from OBS, which has its own scenes.
- **While you share your screen,** a program can't move you to another channel.
- **The microphone** still waits for your talk key, if you use one.
- **More than 50 commands in 10 seconds** stop a program until you press "Let it go on".

A program can never start a share or a camera, read or write messages, change settings, or do anything to
other people.

## On Linux

[The installer](installing.md#linux) puts `null9` into `~/.local/bin`, which most systems search for
commands. Otherwise use the whole path. This joins a channel in the evening, and says so if it can't:

```sh
#!/bin/sh
export NULL9_KEY_FILE="$HOME/.null9-evening"
if ! ~/.local/bin/null9 join "Workshop"; then
  notify-send "Null9 did not join Workshop"
fi
```

`null9` refuses a file with the key that others can read. `chmod 600 FILE` closes it.

A script from `cron` needs one more line, because `cron` doesn't say where your own folder for running
programs is: `export XDG_RUNTIME_DIR=/run/user/$(id -u)`.

## On Windows

The installer changes nothing about where Windows looks for commands, so use the whole path. In a program for
a button box, choose "Open a program" or "Run", and enter:

```text
"%LOCALAPPDATA%\Programs\Null9\null9.exe" --key-file "%USERPROFILE%\null9-box.txt" mute
```

If the program doesn't know names such as `%LOCALAPPDATA%`, write the folder out. "The commands" on the page
"Control pad" shows the path on your computer.

A batch file waits for the answer:

```bat
@echo off
set NULL9_KEY_FILE=%USERPROFILE%\null9-evening.txt
"%LOCALAPPDATA%\Programs\Null9\null9.exe" join "Workshop"
if errorlevel 1 echo Null9 did not join Workshop
```

PowerShell waits for a program with windows only if something takes its output:

```powershell
$env:NULL9_KEY_FILE = "$HOME\null9-evening.txt"
$answer = & "$env:LOCALAPPDATA\Programs\Null9\null9.exe" state
if ($answer -eq "in-call") { "Others can hear you" }
```

## Without the command

A program can also talk to Null9 directly. It opens the socket `null9-control` in `$XDG_RUNTIME_DIR` on Linux.
On Windows, it opens the pipe `\\.\pipe\null9-control-N`, where N is the number of your Windows session. It
writes one line in UTF-8, reads one line, and closes the connection:

```text
null9 1 KEY mute
null9 1 KEY join Workshop
```

The key stands there without its dashes, and a name without quotes. The `1` is the version of this. Null9
ends a connection that says nothing for 2 seconds. A program should first check that the same user
runs the other end, as the command does.
