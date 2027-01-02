# An easier start, and stickers

Seven features that the project owner picked from the feature list. They follow the same rules as the plans for [chat and hosting](chat-and-hosting.md), [the host and tools](host-and-tools.md) and [newcomers](newcomers-and-stepping-in.md). Six of them make it easier to try Null9 and to help with testing, so they come first. The owner approved all seven on 1 January 2027.

| Group | Feature | Size | Needs first | Issues |
| --- | --- | --- | --- | --- |
| **For testers** | [Tell us what went wrong](#tell-us-what-went-wrong) | Medium | Nothing | [#1106](https://github.com/Sinoffate/null9/issues/1106), [#1107](https://github.com/Sinoffate/null9/issues/1107) |
| | [What to try in this version](#what-to-try-in-this-version) | Small | "Tell us what went wrong" | [#1108](https://github.com/Sinoffate/null9/issues/1108) |
| **Finding your way** | [Find a setting](#find-a-setting) | Small | Nothing | [#1105](https://github.com/Sinoffate/null9/issues/1105) |
| | [Help inside the app](#help-inside-the-app) | Medium | "Find a setting" | [#1109](https://github.com/Sinoffate/null9/issues/1109) |
| **Getting it** | [Your own server in one step](#your-own-server-in-one-step) | Medium | Nothing. Better with [the setup check](https://github.com/Sinoffate/null9/pull/1057) | [#1110](https://github.com/Sinoffate/null9/issues/1110) |
| | [Install it the usual way](#install-it-the-usual-way) | Medium | See the table there | [#1111](https://github.com/Sinoffate/null9/issues/1111), [#1112](https://github.com/Sinoffate/null9/issues/1112) |
| **Make it yours** | [Your own stickers](#your-own-stickers) | Small | Nothing | [#1113](https://github.com/Sinoffate/null9/issues/1113) |

**The order:** the screens ([#1104](https://github.com/Sinoffate/null9/issues/1104)), "Find a setting" and the server command can start at once. "Tell us what went wrong" follows with its server part, then "What to try" and the help. Stickers come last.
The six for testers are not behind a switch for later features, because newcomers would never find them there. Stickers are.

## Tell us what went wrong

**Done when:** someone without a GitHub account reports a broken share in two minutes, and the person who runs the server has the log and a picture of it.

- **What it does:** "Tell us what went wrong" stands on the page "Updates", in the help, and on the message that Null9 shows after a fault. It asks what you did, and what happened instead.
- **You can add** up to three pictures and the [debug log](../debug-logs.md). Both are off until you choose them. Your version and system are filled in.
- **You read all of it first.** The last page shows exactly what goes out, the whole log too. You can take out lines and cover parts of a picture. Only then is there a button "Send".
- **Nothing goes by itself,** also not after a crash. After one, the next start shows a single line that offers to tell us, and "Don't ask again".

| Where it can go | What happens |
| --- | --- |
| **To the person who runs your server** | It arrives on their page "Problems", which only accounts that can host may open. "Say that it's from me" is part of what you read before sending, so that they can ask, and you can turn it off |
| **To GitHub** | Your browser opens with the text filled in. You need an account there, and add the files yourself. The app says first that everyone on the internet can read it, that it can't be taken back for good, and that a picture may show private things |
| **Into a file** | For when the server can't be reached, or you aren't signed in |

- **The host can pass one on** to GitHub, after the same look at all of it. The name of the sender is left out, and the app says that the text may still hold names.
- **On the server** a report is kept for 90 days and then deleted, and sooner when its sender takes it back or deletes the account. The host can turn the whole thing off.
- **Nothing about you that you didn't see:** no address, no ids, and no email. The log stays as strict as it is.
- **Limits:** 10 reports a day for each person, and 10 MB for each. Pictures lose their place and camera details, as in chats.
- **The server's own log** is not added. The report has the number of the failed request, and the host can look it up there.
- **Left out:** a service that collects reports from every server, counting crashes, and recording the screen. Null9 has no such place, and shall not get one.

## What to try in this version

**Done when:** a tester opens the list after an update, ticks two things and flags a third, and the host sees all three.

- **What it does:** a test version shows up to seven things that are new in it, below the version on the page "Updates". Each says in one or two sentences what to do and what should happen.
- **"Works"** ticks it. **"Doesn't work"** opens [the report](#tell-us-what-went-wrong) with that test filled in. **"Skip"** hides it.
- **Your ticks stay on your device.** "Send my results" makes one report of them, with the same look before it goes.
- **Only what you can test:** the list leaves out what needs another system, or a switch that is off. What needs a second person says so.
- **Where it comes from:** a file in the app. A change that people would notice adds its test there, in the same pull request. The long lists on GitHub ([#372](https://github.com/Sinoffate/null9/issues/372), [#1026](https://github.com/Sinoffate/null9/issues/1026)) are its start, and stay for tests with several people.
- **Something stays in the list** until you ticked it or the next stable version is out, so that nobody misses one by updating every day.
- **No pop-up.** A dot beside "Updates" shows that there is something new to try, and goes away once you looked.
- **Left out:** points and ranks for testers.

## Find a setting

**Done when:** typing "echo" shows the switch for it, and a press opens the page with that switch in sight and marked.

- **What it does:** a box at the top of the settings. Results show the name of the setting and the page it is on.
- **Other words count too.** "Echo" finds "Background noise", and "mic" finds "Microphone". Each setting has a few such words, and words from other apps among them. Small typing mistakes don't matter.
- **Settings of a server** have the same box. It shows only what you may change.
- **What isn't there says why:** "Hotkeys work on a computer only."
- **The [quick switcher](chat-and-hosting.md#quick-switcher)** finds settings as well, below channels and people.
- **It works without a connection,** and nobody learns what you typed.
- **It can't go stale:** a test opens every page of the settings and fails if a switch there can't be found by its name.

## Help inside the app

**Done when:** someone without internet types "nobody hears me", and a button in the answer opens the microphone test.

- **What it does:** about 40 short answers, sorted into starting, talking, sharing, writing, and running a server. Each is at most six lines, and most have a button that leads to the right place.
- **Where:** "Help" at the bottom of the settings and before signing in. Where something often goes wrong, such as a blocked microphone, a question mark opens the answer for it.
- **One search for both.** The help and the settings share their search, so "echo" shows the switch and the answer about it.
- **The same text everywhere:** the answers are files in the repository. The app carries them, and the [guide for testers](../getting-started.md) links to them, so that no answer is written twice.
- **The right answer for you:** one for Android doesn't show on Windows. An answer about something that you aren't allowed to do says whom to ask.
- **"This didn't help"** leads to [telling us](#tell-us-what-went-wrong). Nothing is counted or sent by itself.
- **The buttons can't go stale:** a test presses each one.
- **Left out:** videos, a chat with an AI, and pages for everything. The long guides stay on GitHub.

## Your own server in one step

**Done when:** someone with an empty Linux machine, Docker and a domain has a running server after one command and five questions, and the app shows its first account page.

- **What it does:** a script from our releases gets the finished server, asks a few questions, sets up the keys, starts everything and [checks it](newcomers-and-stepping-in.md#check-my-setup). At the end it shows the address and the setup code. Nothing is built on the machine, so it also works on a small one.
- **The questions:** the domain, whether another web proxy is there, what people see as your name and contact, nightly backups, and updates from the app. Each has a good choice already, and says what it means.
- **It looks before it asks:** Docker and its version, free space, ports that are taken, and whether the domain points to this machine. What is missing comes with the command for it.
- **It never does this by itself:** install Docker, change the firewall or the router, or touch other containers.
- **Safe to run again.** It goes on where it stopped and keeps the keys. On a machine that has a server already, it says so and changes nothing.
- **Two lines, not one blind one.** The guide first downloads the script and then runs it, so that you can read it in between. The guide shows the script's hash.
- **Checked before it is unpacked:** the script holds our public key. It gets a small, known program for checking signatures, compares that program's hash, and checks the server package with it. A wrong signature ends everything.
- **Until the first stable version is out,** it sets up the newest test version, and says so.
- **The same server as today.** It lands in the folder that [the guide](../self-hosting.md) uses, so updates, backups and moving work unchanged.

**On Unraid,** the same command works in its terminal, knows Unraid's folders, and prints what to enter in Nginx Proxy Manager. A template in its app store has to wait:

- A template there is for one container, and Null9 has several. Unraid 8 puts whole groups of them into its store, and its public test starts [in 2027](https://unraid.net/unraid-8).
- The store asks for [an open source licence](https://ca.unraid.net/submit/help) on the repository with the templates.

## Install it the usual way

**Done when:** `winget install` brings the first stable version to a Windows PC, and a tester's Android phone gets new versions through F-Droid.

These places have rules, and they were read on 1 January 2027. Not all of them fit Null9 today:

| Place | What its rules say | What we do |
| --- | --- | --- |
| **winget,** Windows | [Takes installers from the maker's own release page](https://learn.microsoft.com/en-gb/windows/package-manager/package/windows-package-manager-policies). Each version is a pull request at Microsoft's repository, checked by people | **Yes, with the first stable version** |
| **F-Droid,** Android | Its own list takes [only free and open source apps](https://www.f-droid.org/en/docs/Inclusion_Policy/) that it builds itself. Its app can also follow [a list of our own](https://f-droid.org/en/docs/Setup_an_F-Droid_App_Repo/) | **Two lists of our own, on GitHub Pages:** one for stable versions, and a separate one for test versions, which can start now. People add one once with a picture code. F-Droid's own list needs a licence first |
| **Arch user repository** | New accounts are [closed since a wave of harmful packages in 2026](https://linuxundich.de/en/arch-linux-aur-registration-closed/), with no date | **A package file in our releases, with the first stable version,** for `makepkg -si`. It goes to the repository once accounts open |
| **Flathub,** Linux | Its packaging files [must not be made with AI](https://docs.flathub.org/docs/for-app-authors/requirements), AI in the app has to be named and can be a reason to refuse it, and it takes stable apps only | **Not now.** Null9 is largely made with AI, as its history shows. A person would have to write and look after the packaging |

- **Stable versions only,** signed with the owner's own key. The one exception is the F-Droid list for test versions. It has another name and another key, and says that it is less protected, as [test versions](../decisions/0009-test-versions.md) are.
- **The key of the stable F-Droid list** stays offline with the owner, like the keys for releases. So each stable version has one more step for the owner, which the script for signing takes along.
- **Until then,** testers on Windows and Linux go on as today, with the download and the updates in the app.
- **Updates have one owner.** An app from winget, Arch or F-Droid leaves updating to them, and its page "Updates" says so. Otherwise both would replace the same files.
- **The same files as today,** with the same signatures. No place builds its own Null9.
- **GitHub Pages sees internet addresses,** as it does for updates now. The guide says it.
- **Left out:** the Microsoft Store, Google Play and Snap. They want accounts of their own, and Google Play costs money.

**Android is about to ask who made an app.** From 2027 on, Google brings [a check of developers](https://developer.android.com/blog/posts/android-developer-verification-2027) to all countries, over several months. It covers every way to install, downloads from GitHub too.
Without it, people have to take extra steps, among them [a wait of 24 hours](https://www.guigui-tech.dev/en/blog/android-developer-verification-2027).
There is a free kind for up to 50 devices, and one for everyone, which costs 25 dollars once and needs the owner's identity. **That is the owner's choice,** and nothing is registered before they made it.

## Your own stickers

**Done when:** a moderator makes a sticker from a picture in the channel, and a member sends it with two presses.

- **What it does:** a sticker is a picture that stands alone as a message, about four times as large as a line of text is high, and up to 160 pixels. It has no frame and no file name.
- **Making one:** "Make a sticker" in the menu of a picture, or from a file. You move and zoom it, choose a shape (as it is, round, or cut out by hand with the mouse or a finger), and may add an outline and a few words.
- **Who makes them:** people who may add emoji and GIFs already. Nobody needs a new permission.
- **Not from a private message:** "Make a sticker" is missing on pictures there. They are sealed, and a sticker would put one on the server for everyone.
- **Sending:** a third tab beside emoji and GIFs in the window of the emoji button, with the ones you used last. A press sends it, or adds it to an answer. In private messages it travels sealed, like a picture.
- **The person in the picture has a say.** Whoever posted the picture is told and can take the sticker back. "It shows me. Take it off" is there for everyone, as on the [photo wall](game-nights.md#photo-wall).
- **Moving ones** work too, and stand still for people who turned movement off.
- **Limits:** 500 for a server, and 500 KB for each.
- **Taking one out** takes it out of old messages too, and its name stays there as text. Deleting an account removes the stickers that the person added.
- **With a screen reader** it is read by its name, so each needs one.
- **An older app** shows an ordinary picture.
- **Left out:** sticker packs from the internet, a shop, and cutting people out by itself.

## What Security said

`security-engineer` agreed to all three parts on 1 January 2027, with the conditions above: reports that go only by hand and after reading, package places with stable versions only, and a server command that checks what it runs. Each part gets its review again when it is built. The page on [debug logs](../debug-logs.md) changes its promise from "never sends it" to "only when you press Send, after you read it".

## Choices that the owner may want to change

| Choice | What we took |
| --- | --- |
| Where reports go | To the person who runs the server, or to GitHub. There is no central place |
| How long they stay | 90 days |
| Packages for test versions | Only a separate F-Droid list. The rest starts with the first stable version |
| Flathub | Not now, because of its rule about AI |
| A full licence | Not needed for this plan. An open source one would open F-Droid's own list and Unraid's store |
