# Screens for the host

**Status:** Proposals for [#604](https://github.com/Sinoffate/null9/issues/604), which come after release
0.5.1. The project owner agreed to [what each feature does](https://github.com/Sinoffate/null9/pull/560) on
2026-12-30. The screens are our choices, and what they added is listed under
[beyond the plan](#beyond-the-plan). Tasks, newcomers and moving in are in [screens of their
own](tasks-and-newcomers-screens.md).

The rules from [main screens](main-screens.md) hold here too. Names and numbers in the pictures are examples.

## Where to find them

The places follow [the map of the app](https://github.com/Sinoffate/null9/pull/675).

| What | Where | Who |
| --- | --- | --- |
| [Health](#health) | The settings, under "This machine" | Accounts that can host |
| [What takes up space](#what-takes-up-space) | Behind "Server" in the settings, and from the warning on "Health". Someone who can't open "Server" has it in the list of the settings | People who may delete messages in at least one channel |

## Health

For [#617](https://github.com/Sinoffate/null9/issues/617). The server's half is in
[#673](https://github.com/Sinoffate/null9/pull/673).

![How the machine does](desktop-health.png)

- **What needs doing comes first,** with what helps and a button for it. Without any, the line is "Everything is fine".
- **Six cards** say how it is now: "Fine", "Watch" or "Act now", each with its own sign. Color never says it alone.
- **"Full in about 5 weeks"** comes from the last 7 days. It is left out with less than 3 days to go by, or when the space is not
  getting less.
- **The processor** never warns, because a short peak means nothing.
- **"The last 7 days"** has a chart for each, never two scales in one. Pointing at it, or the arrow keys, shows the value and the
  time. "Show as a table" has the same numbers.
- **Backups** have a page of their own, from [#642](https://github.com/Sinoffate/null9/issues/642).

![The same in a light theme](desktop-health-light.png)

![The health of the machine in all its states](desktop-health-states.png)

- **The warning** goes to each account that can host, once for "Watch" and once for "Act now". It comes again only after things were
  fine in between.
- **Something that can't be measured** says "Not known". It never says "Fine".
- **No names** of files, people or channels are on this page.

**Colors:** the lines and bars are `#3f95dd` in the dark theme and `#1c6fc0` in the light one. Both have at least 3:1 against
their background.

| From | What |
| --- | --- |
| The server | How the machine is now, with a word for each part, and the last 7 days |
| | The warnings, once for each account |
| The app | "Full in about 5 weeks", from the last 7 days |

## What takes up space

For [#609](https://github.com/Sinoffate/null9/issues/609).

![What takes up space, and clearing old large files](desktop-space.png)

- **By channel, person or kind.** Only channels where the person may delete messages count, and the page says so.
- **"Clear old large files"** lists each file before anything happens. Each can be unticked.
- **Pinned files** are in the list, but not ticked.
- **Files that come in later** are never cleared, because only the list on the page counts.

![What takes up space in all its states](desktop-space-states.png)

- **The question** names the number and the size, on its button too.
- **The message stays** and says that its file was cleared. Its words are not touched. An older app says it only when someone
  loads the file.
- **"Bring back"** works for 7 days. The space is free only after them, and the page says so.
- **The host** can end the 7 days early when the disk is nearly full, after one more question.
- **The host sees totals** for each server on the machine, and one for private messages. Names of files are not there. They stand on "Health", and at the
  end of this page until "Health" is built.
- **The log** has who cleared how many files and how much space, without the names of the files.
- **A file that a report holds** stays with the report. The page doesn't tell moderators that there is one, and only the
  host's total counts it.

![The health of the machine and what takes up space on Android](android-host.png)

**Keyboard and screen reader:** the bars are a list, "raids, 20 GB, 1 of 4". In the list of files, Space unticks, and the new sum is
announced once, after the last change. After clearing, the focus goes to the line that says how many were cleared.

| From | What |
| --- | --- |
| The server | The sums by channel, person and kind, for channels where the person may delete messages |
| | Files by size, age and channel, in pages |
| | Clearing a list of files, with those that could not be, and bringing them back for 7 days |
| | For the host: totals for each server, and ending the 7 days early |

## Beyond the plan

1. **"Full in about 5 weeks"** on "Health".
2. **"Show as a table"** for the charts.
3. **People who may delete messages** but not change the server find "What takes up space" in the list of the settings.
