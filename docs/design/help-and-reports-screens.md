# Screens for finding help and telling us what went wrong

**Status:** Proposals for [#1104](https://github.com/Sinoffate/null9/issues/1104). The project owner agreed to the features on
2027-01-01 and has not seen the screens yet. What the screens added to the plan is listed under [beyond the plan](#beyond-the-plan).

| Feature | For |
| --- | --- |
| [Find a setting](#find-a-setting) | [#1105](https://github.com/Sinoffate/null9/issues/1105) |
| [Tell us what went wrong](#tell-us-what-went-wrong) | [#1106](https://github.com/Sinoffate/null9/issues/1106), [#1107](https://github.com/Sinoffate/null9/issues/1107) |
| [What to try in this version](#what-to-try-in-this-version) | [#1108](https://github.com/Sinoffate/null9/issues/1108) |
| [Help](#help) | [#1109](https://github.com/Sinoffate/null9/issues/1109) |
| [Problems, for whoever hosts](#problems) | [#1107](https://github.com/Sinoffate/null9/issues/1107) |

The rules from [main screens](main-screens.md) hold here too. Names and numbers in the pictures are examples: Ann hosts nullHybrid, and Tess
is a member. Stickers, from the same plan, have [a page of their own](sticker-screens.md).

## Where to find them

The places follow [the map of the app](where-things-go.md).

| What | Where | Who |
| --- | --- | --- |
| Find a setting | The box at the top of the settings, and Ctrl+F there | Everyone. In the settings of a server, whoever can open them |
| Tell us what went wrong | The bottom of the page "Help". Also at the end of an answer, on "Updates" beside what to try, and on the message after a fault | Everyone, also before signing in |
| What to try in this version | "Updates", below the version | Everyone with a test version |
| Help | The bottom of the settings, below a line, and below the buttons before signing in | Everyone |
| Show the tour | "Help", in the group "Starting" | Everyone who is signed in |
| Problems | "This machine" in the settings of a server, after "Health" | Accounts that can host |

- **If the reports are built before the help,** they start on "Updates" alone, and get their line on "Help" once it is there.
- **The tour** moves from "Updates" with the help. The last note of the tour says "under Updates" today, and changes in the same pull request.

## Find a setting

![Typing "echo" in the settings](desktop-find-setting.png)

- **The results take the place of the list of pages.** The open page stays as it is until a result is pressed. Clearing the box brings the list back.
- **The page opens with the setting in sight,** and a yellow frame around it. The frame stays until the next press or key. It doesn't blink or fade.
- **Each result** has the name of the setting, and the page it is on below.
- **Until the help is built,** the box says "Find a setting", and there is no heading "Help" in the results.

![The search in all its states](desktop-find-setting-states.png)

- **What can't be used here** stands last, under "Not on this device" or "Not here", with the reason. It can be reached and read, but not opened.
- **In the settings of a server,** what this person may not change isn't in the results, and nothing hints at it.
- **A setting in a closed part** of its page opens that part.
- **What was typed** is forgotten when the settings close. It isn't in the debug log.

## Tell us what went wrong

It has two pages. On the first one the person writes, on the second one they read all of it and choose where it goes.

![Writing down what went wrong](desktop-tell-write.png)

- **The line at the top** keeps it apart from two others that sound alike. "Report" in the menu of a person or a message goes to the moderators, and
  "Something broke…" in the plus is about the group's own machines.
- **Pictures and the log are off** until the person adds them. The picture here was chosen from a file, or pasted.
- **"How much of the log"** is there once the log is on: the last hour, today, or all of it. The last hour is chosen at first, because nobody reads
  two thousand lines.
- **"Nothing is sent yet"** stands beside the button, and the button says what comes next.

![Reading all of it before it goes](desktop-tell-read.png)

- **The text at the right is the text that goes,** letter for letter. It isn't a summary. What goes with it, such as pictures, is at the left.
- **The cross beside a line** of the log takes it out. In its place stands "1 line was taken out here", which goes along. Whoever reads the log
  would otherwise look for a fault that isn't there.
- **"Say that it's from me"** is on. Turning it off removes the line "From" from the text at once.
- **The line "From"** has the name and nothing else. The name of the server isn't sent, because one host can read reports from several servers.
- **The button names who gets it:** "Send to Ann", "Open GitHub…" or "Save the file…".
- **Changing where it goes** changes the text. For GitHub, the line "From" is gone and can't be turned on.

![Covering a part of a picture](desktop-tell-cover.png)

- **A cover is solid,** never a blur. What was under it is cut out of the picture before it leaves the device.
- **Pulling on the picture** makes a cover. "Another cover" makes one in the middle, for the keyboard.

![Telling us, in all its states](desktop-tell-states.png)

- **After a crash,** the line is there once at the next start. Null9 sends nothing on its own, and "Don't ask again" counts for all later crashes.
- **GitHub** has its own question, with the three things that the person has to know. "Report it privately" leads to the private form for
  security faults on GitHub, and nothing is filled in there.
- **Without a server,** "Into a file" is chosen, so there is always one way that works.
- **What the person wrote** is kept until Null9 closes, and never written to the disk.
- **"What you told Ann"** stands at the bottom of "Help", above the line that leads here, for as long as there is something in it. "Take it back" deletes it on the server.
- **Without a name,** the page says that the server still keeps who sent it. It needs that for taking back, for the limit, and for deleting an account.

## What to try in this version

![What to try, on the page "Updates"](desktop-what-to-try.png)

- **Each test** says what to do and what should happen. Once it is ticked, it closes to one line.
- **Five are shown,** and the rest with "Show 2 more". Patch notes and everything else on the page come below.
- **"Doesn't work"** opens the report. Only after that, or after going back, is the test marked.

![What to try in all its states](desktop-what-to-try-states.png)

- **The dot beside "Updates"** is the only sign, and goes away once the page was open.
- **"Send my results"** uses the second page of the report, with the same look at all of it. It has one line for each test: works, doesn't work with
  the words written for it, or not tried.
- **The list and its heading are gone** in a stable version, and when a version has nothing to try.

## Help

![The help, with its five groups](desktop-help.png)

- **Forty answers in five groups:** starting, talking, sharing and streaming, writing, running a server. One group is open at a time.
- **"Tell us what went wrong"** is always at the bottom of this page, also when no answer was opened.
- **"Help" stays in view** at the bottom of the list while the pages above it scroll. The list of a server has about 20 pages, and would push it out of sight.
- **"Starting"** ends with "Show the tour". It isn't an answer, so it isn't counted.
- **One search.** The box at the top of the settings finds answers too, so the page has no second box. On a phone, and before signing in, the page has
  its own.

![An answer, and the search that found it](desktop-help-answer.png)

- **The yellow button** leads to where it gets solved. Each answer has one yellow button at most.
- **"Close to this"** has up to three other answers.
- **"This didn't help"** opens the report. Nothing is counted.

![The help in all its states](desktop-help-states.png)

- **A question mark** stands only where something often goes wrong: a blocked microphone, a server that doesn't answer, a share that is black, a key that
  does nothing in a game. Nowhere else.
- **What someone may not do** has no button. The answer names a role to ask, if the person can see that role, and otherwise says "Ask whoever runs the server".

## Problems

![What members told the host](desktop-problems.png)

- **A yellow dot** marks those that were not opened yet. The number beside "Problems" counts them.
- **The request number** is below the log, if there is one. The server never adds its own log.
- **"Write to Tess"** opens a private message. Without a name, the button is missing.
- **The day on which it gets deleted** is always in sight.

![Passing one on to GitHub](desktop-problems-pass-on.png)

- **The host reads all of it again,** and can take out lines, change the words and cover parts. The member's name is gone already.
- **What the host changes** is only in what goes to GitHub. The report on the server stays as it came.

![Problems in all its states](desktop-problems-states.png)

- **What members write is shown as plain text.** Links in it can't be pressed, and nothing in it is run or loaded.
- **The host hears of a new one** while Null9 is open, in one line without any words of the report. Nothing is sent to a phone whose app is closed. The
  number beside "Problems" is there at the next start.

## On Android

![Searching, writing, where it goes, and all of it](android-tell.png)

- **There isn't room** for the text beside the choices. So "Send" works only once "Read all of it" was opened, and the page says so. It can be
  sent from there too.
- **The results of the search** fill the page below the box.

![What to try, the help, an answer, and Problems](android-help.png)

- **On a phone "Problems"** is a list, and one report is a page of its own.
- **Opened from a call,** mute, deafen and leave stay in view on all of these pages.

## Keyboard and screen reader

- **Ctrl+F** goes to the box. The down arrow goes into the results, Enter opens one, and Escape clears the box. A second Escape closes the settings, as today.
- **A screen reader hears the number of results** once typing stops, such as "4 results". After Enter, the focus is on the setting itself, so its
  name and its state are read.
- **The text that goes out** is one region that can be read line by line. Lines of the log are a list. Delete takes out the line with the focus, and
  Ctrl+Z brings it back. "Line taken out" is said aloud.
- **Covers** can be moved with the arrow keys and made larger or smaller with Shift and the arrow keys. Each is read as "Cover 1", with its place.
- **The three places to send it to** are one group of choices, and their warnings are read with them.
- **"Works" and "Doesn't work"** have the name of the test in what is read out. Signs and words carry the meaning, never color alone.
- **The answers** have real headings and numbered steps. After a button of an answer, "Back" returns to the same place in it.
- **Sending, sent and failed** are said aloud, and the focus doesn't move.

## In the other interfaces

All pages here open in the normal view, as the settings do. `/help` opens the help, and the words after it are searched for.

## Beyond the plan

1. **Help is at the bottom of the list of pages,** below a line, always in view, and not under one of the headings. The reports and the tour have their home there.
2. **"How much of the log"** starts with the last hour.
3. **Lines that were taken out leave a line behind** that goes along.
4. **On a phone, "Send" waits** until the text was opened. On a computer the text is beside the button, so nothing waits.
5. **"Without a name" says what the server still keeps.**
6. **A report that isn't sent** stays until Null9 closes.
7. **"Report it privately"** is on the question before GitHub.
8. **The host can change the words** before passing one on.
9. **"Skip" can be undone,** and skipped tests can be shown again.
10. **Before signing in,** the help starts with four questions that fit there.
