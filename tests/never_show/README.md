# Trial of apps that never show

This tries whether the share part can always tell, before a picture is sent, that no window of a chosen
app is in it, for [#825](https://github.com/Sinoffate/null9/issues/825). While one is, viewers would see
the pause card instead of the whole picture. Nothing here is part of the app, and nothing is sent
anywhere: the trial only notes which pictures would have been.

## Result

**It works, and we recommend to build it, with the whole picture covered.** In 10,002 times that a chosen app
came onto the screen and went away again, none of the 225,325 pictures that would have been sent showed it.
In 9,319 of these times, pictures were being sent right before the app came.

**Covering only the window is not safe,** and we don't see how it could be. See [below](#covering-only-the-window).

**"Never" is too strong a word.** Some ways to show an app [can't be found](#what-cant-be-hidden). Zero in about
10,000 also means only that it fails less often than about 3 times in 10,000, on this machine and in the
ways that we tried.

Measured on 2026-12-31 on GitHub's Windows Server 2025 machines, which have one screen and no graphics
card. The app was made up, and it was tried only there.

## What the check needs

Each line adds to the one above it, up to "strict":

| Rule | Pictures sent | of them with the app | in how many times |
| --- | --- | --- | --- |
| Look at the windows after each picture, before it is sent | 501,524 | 66,410 | 8,757 |
| Also listen to what Windows tells about windows | 485,591 | 58,606 | 8,058 |
| Also hold back pictures for 100 ms after the last sign of the app | 432,272 | 27,172 | 7,778 |
| for 200 ms | 378,601 | 2,290 | 1,777 |
| for 300 ms | 327,646 | 28 | 13 |
| for 400 ms | 276,546 | 3 | 3 |
| **for 500 ms (strict)** | 225,325 | **0** | **0** |
| for 1000 ms | 96,290 | 0 | 0 |

And what happens if one part of "strict" is left out:

| Left out | Pictures with the app | in how many times |
| --- | --- | --- |
| What Windows tells | 10,154 | 1,941 |
| The desktop's own views, such as Alt+Tab | 10,776 | 600 |

- **Waiting for a check after the picture is not enough,** which is what the plan had in mind. Windows goes on drawing a
  window for a moment after it is gone, because it fades out. A list of windows no longer has it then.
- **The rest should be 1 second, not 500 ms.** Three pictures showed the app more than 400 ms after its last sign, so 500 ms has little
  room. Another computer may be slower. It costs the viewers one more second of the card.
- **Windows leaves its own views out of the ordinary list** (`EnumWindows`). Windows+Tab got through until we also
  walked through all windows with `FindWindowEx`. Any window of explorer.exe counts as a view unless we know it to be
  harmless, so that a new one in a later Windows is covered too.
- **A window that shows for under 20 ms** is often gone before the check. Only Windows' own events tell of it.
- **The last picture before the screen stands still** was made during the rest, and no newer one comes. The share must ask
  Windows for a new one after the rest, and never send the old one.
- **Events pile up while the screen stands still.** The share part has to take them in then, too.

## How the app came

| | Times | Showed in a picture | Pictures were being sent just before |
| --- | --- | --- | --- |
| New window | 1,186 | 1,186 | 1,186 |
| Hidden window shows | 1,210 | 1,210 | 996 |
| Back from the taskbar | 1,160 | 1,153 | 1,092 |
| Moves in from outside of the screen | 1,088 | 1,088 | 886 |
| Program starts | 1,046 | 1,046 | 1,046 |
| Pop-up | 1,186 | 805 | 1,186 |
| Menu | 1,064 | 709 | 1,064 |
| Shows for under 20 ms | 1,066 | 1,063 | 1,066 |
| Alt+Tab | 204 | 204 | 204 |
| Windows+Tab | 198 | 198 | 198 |
| Preview on the taskbar | 198 | 198 | 198 |
| All windows come back after Windows+M | 198 | 198 | 197 |
| Back from another desktop | 198 | 198 | 0 |

- The five kinds of windows, and the last two rows, were then moved, put behind another window and in front again. They
  went away in different ways: closed, hidden, minimized, or with the program ended. The others only came and went.
- **Half of the times, the app ran as administrator** and the check did not. It finds such windows all the same, and Windows also tells of
  them. We made sure that Windows really kept the two apart: the check could not send the app a message.
- **Coming back from another desktop** always began while pictures were still held back, because the sign of the desktop's number was
  open. So this row says that it was covered, but not how fast.
- **Apps from Microsoft's store** show their window inside one of another program. The check found that of Windows' settings, tried once in
  each job, without counting pictures.

## What it costs

- **Delay:** the check took 0.10 to 0.16 ms in the middle, up to 2.4 ms for 99 of 100 pictures, and 31 ms at worst. The picture
  waits only for that. The machines were busy meanwhile, because the processor did the work of the graphics card.
- **Processor time,** with 60 checks a second, as a share of one core:

| Windows on the desktop, hidden ones too | One check, in the middle | Processor |
| --- | --- | --- |
| about 80, nothing else open | 0.05 to 0.10 ms | 0 to 0.6 % |
| about 180 | 0.11 to 0.18 ms | 0.2 to 1.7 % |
| about 380 | 0.24 to 0.38 ms | 1.4 to 3.1 % |

Windows counts processor time in coarse steps, so the small numbers are rough. Nothing moved on the screen while we measured this. Many windows
that move make more events, and we did not measure that.

## What can't be hidden

- **Another program that draws the app.** Any program may show a
  [live picture of another's window](https://learn.microsoft.com/en-us/windows/win32/api/dwmapi/nf-dwmapi-dwmregisterthumbnail), as
  some replacements for the taskbar do. If the app's own window is off the screen, the check finds nothing. We tried it: 196 of the 200
  pictures that were sent showed the app. The same goes for a recorder or a magnifier that shows it.
- **The app's icon and name** on the taskbar. The trial did not look for them.
- **What the plan lists already:** a page in a browser tab, a notification, the sound, and what someone copies elsewhere. A password manager
  inside a browser belongs to the browser.
- **Another program of the same maker.** The check compares the file that runs. An app of several programs needs all of them on
  the list.

## Covering only the window

The trial also compared where the app showed with where Windows said its windows were, now and at the check before:

- In 9 % of the pictures (1,965 of 22,185) in which a window was found and no view was open, part of the app was outside of it. Windows shows a moving
  or opening window somewhere else than where it says.
- After a window is gone, it still shows, and there is no place to cover at all.
- Alt+Tab and the like show the app wherever they want.

It would only be safe if Windows itself left the window out. For that,
[only the app's own program can ask](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-setwindowdisplayaffinity).
We found nothing in [Windows' capture](https://learn.microsoft.com/en-us/uwp/api/windows.graphics.capture.graphicscapturesession)
that leaves out windows of others.

## Not known yet

- **Several screens.** GitHub's machine has one. A window next to the screen stood in for one on another screen, and the check compares
  places, but nobody tried it with two.
- **A real computer:** a graphics card, a faster screen, HDR, Windows 10 and 11, and real apps.
- **The share part itself.** The trial captures as it does, but with a small program of its own. Pictures that are being encoded when the app comes are not
  part of it. The [leak test](https://github.com/Sinoffate/null9/pull/671) is for that.
- **The view for placing windows side by side,** and a screen that is locked.

## How it works

| File | What is in it |
| --- | --- |
| `src/guard.rs` | The check |
| `src/watch.rs` | Takes each picture, checks after it, and looks for the app's color in it |
| `src/judge.rs` | The rules. They all judge the same pictures afterwards, and `cargo test` tests them |
| `src/act.rs` | Makes the app come and go, and counts |
| `src/chosen.rs` | The made-up app. All that it draws is magenta |
| `cost.ps1` | Measures what the check costs |

It never opens, reads or changes another program. It only asks Windows about windows and which file a program runs.

## Run it

The "Never show trial" workflow does it on GitHub, 50 times for each change here. For more, start it by hand with a number of times
and a seed. The 10,002 times were six runs of 1,667 with the seeds 1 to 3
([the run](https://github.com/Sinoffate/null9/actions/runs/52876894722)).

On a Windows computer, it presses real keys, moves the mouse, minimizes your windows, and takes away the desktop's picture and
icons until you sign in again. So use one that nobody needs, with a screen of 1024 x 768, and start it as administrator:

```powershell
cargo build --release
target\release\never-show-trial.exe act 100 ordinary 1
target\release\never-show-trial.exe act 100 administrator 1
./cost.ps1
```

It ends with an error if a picture got past the strict rule.
