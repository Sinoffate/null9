# Screens for a spare server

**Status:** Proposals for [#741](https://github.com/Sinoffate/null9/issues/741). The project owner agreed to
[the feature](../plans/chat-and-hosting.md#a-spare-server) on 2026-12-30 and has not seen the screens yet. What happens behind them is set
in [a spare server](../spare-server.md), which counts over this page. What the screens added is listed under [beyond the
design](#beyond-the-design). They are for [#744](https://github.com/Sinoffate/null9/issues/744),
[#745](https://github.com/Sinoffate/null9/issues/745) and [#746](https://github.com/Sinoffate/null9/issues/746).

The rules from [main screens](main-screens.md) hold here too. Names, addresses and numbers in the pictures are examples.

## Where to find them

The places follow [the map of the app](https://github.com/Sinoffate/null9/pull/675).

| What | Where | Who |
| --- | --- | --- |
| The machines, and a planned change | "Spare server" in the settings, under "This machine" | Accounts that can host |
| "Take over" when the main is gone | The notice at the top of the window | Accounts that can host |
| The line after a takeover | The notice at the top of the window | Everyone |
| "Not on the spare yet" | Where the removal was made, and in the log | Whoever did it. In the log, whoever may read it |
| Removals to do again | A window after the takeover, and then the notice at the top | Whoever did them |

**Words:** the app says "machine 1" and "machine 2", by the numbers that they get when they are added. "The spare" would soon be
the wrong name for one that took over.

## The page

![The machine in charge and the one that follows](desktop-spare.png)

- **How old the copy is** comes first, because only that counts. It is counted on each second while the page is open.
- **"Let it take over…"** is for a planned change, such as moving to a new machine. Nothing is lost then.
- **What someone with the spare can read** always stands here.

![The spare server in all its states](desktop-spare-states.png)

- **There is no button to add one,** and the page says why. It shows the command and links the guide.
- **Four words** say how it is: "Follows", "Copying", "Behind" and "Away". Each has a sign of its own, and color never says it alone.
- **"Take a spare away"** stands below the machines, with its command. It says that the server gets new keys and seals the keys of authenticator apps anew, that
  the copy stays on the other machine, and that it would have to copy everything to follow again.
- **"Stopped"** is a machine that was in charge, came back and saw a newer takeover. It lets nobody in.
- **"Behind"** starts at one minute.
- **The host gets a notification** when a spare has been away for an hour, and once more after a day. Do not disturb holds it back.
- **Members** read on the page about who runs the server that there are copies, and how many. Not where.

## Taking over

![The machine in charge doesn't answer](desktop-spare-gone.png)

- **After 30 seconds** without an answer, the app asks the other machines, and the notice comes. Until then it says "Reconnecting", as today.
- **Everyone else** reads that Null9 keeps trying, and has nothing to press.
- **Messages can still be written.** They wait on the device, and are sent when a machine answers.
- **The people in a call** are dimmed, because nobody knows whether they are still there.
- **"Wait"** makes the notice the same as for everyone. The button stays on the page "Spare server".

![The question before taking over](desktop-spare-take-over.png)

- **The question is the largest thing** in the window, because only a person can answer it. Below it stands what happens if the answer is wrong.
- **"It is hard to undo"** has a warning sign and stands in bold with the rest of what happens.
- **"The copy is from 21:13:52"** and how many servers it counts for are always there.
- **The password and the second step** are in the same window. The second field is there only for people who have one. A security key asks when the button is pressed.
- **An account that is tied to an own login service** ([#740](https://github.com/Sinoffate/null9/pull/740)) has no Null9 password. In place of the field there is "Confirm in the
  browser", and the page there names the step. If that service doesn't answer either, the account that keeps its password can do it, or it is done on the machine.
- **Someone who is in a call** keeps the call panel in view beside the window, not dimmed, as with every window. It says "Reconnecting" if the call is cut off. Mute,
  deafen and leave work until the call ends.
- **Enter in a field** doesn't take over. The button has to be pressed.

![Taking over in all its states](desktop-spare-take-over-states.png)

- **A copy that is more than an hour old** has no button. The window says why, and what to do.
- **A change that can't finish** changes nothing, if the main still runs. If not, the door stays shut until all steps are done.

## Afterwards

![The line that everyone sees](desktop-spare-after.png)

- **One line for everyone,** once on each device, until "Got it". It names no person. After a planned change it says only "Null9 runs on machine 2 since 21:14."
- **The app loads everything again** from the machine that took over, because the numbers of messages and events are new there. A line says so while it does.
- **Someone who was in a call** gets "Join again" where the call panel was. Nothing joins by itself, and the microphone is off.
- **If the copy was old,** everyone signs in again first, and the page says why.

![Removals that the spare never got](desktop-spare-removals.png)

- **All are ticked,** and nothing happens before the button is pressed. The button says how many.
- **The server checks the permission again** for each one.
- **"Later"** keeps them as a notice at the top, for up to 7 days. The cross does the same.

![Removals and the first minutes after a takeover](desktop-spare-removal-states.png)

- **"Not on the spare yet"** never sounds as if the removal had failed. The first words say that it counts.
- **With several spares,** the note goes once one of them has the removal. The app still remembers it until all have it, and compares with the machine that took over. So
  a ban that only the third machine has is offered again when the second takes over.
- **What makes no sense any more** stays in the list with the reason, so that nobody wonders.
- **One's own password** can't be repeated by the app, because it isn't kept. "Change it" opens that page.

## On Android

![The page, the notice, the question, the line afterwards, and removals](android-spare.png)

- **The question is a page,** and the buttons stay above the keyboard.
- **On a locked phone** a notification says "A server of yours needs you" and no more.

## Keyboard and screen reader

- **The notices** take no focus. A screen reader reads each once, and F6 goes to it.
- **The window** starts on its heading, then the question, what happens, and the fields. The button is last.
- **While it takes over,** each finished step is said once.
- **The removals** are a list with boxes. Space unticks, and the new number on the button is said once, after the last change.

## What it needs

| From | What |
| --- | --- |
| The server | For hosts: each machine with its number, address, version, age of the copy and missing files |
| | From a spare that waits: how old its copy is, and taking over. Separate answers for a wrong password, no tries left, a copy that is too old and an account that can't host |
| | The steps while it takes over |
| | After a takeover, for everyone: since when, and from when the copy was. For hosts, also who did it, and what was set aside on the old machine |
| | That a machine stopped because another one took over |
| | For each removal, which spares have it, and after a takeover, whether the machine in charge has it |
| | How many spares there are, on the page about who runs the server |
| The app | The list of machines, from the main |
| | The removals of the last 7 days that at least one spare lacks, until all have them or they are answered. Never a password |
| | Whether this account could host when the main last answered, which decides only what the notice shows |

## In the other interfaces

The notices come through the shared ones above the interface. The page and the windows open in the normal view, as all settings do.

## Beyond the design

1. **A planned change has a button** on the page "Spare server". The design describes the change, and not where it starts.
2. **"Behind"** from one minute on.
3. **The machines have numbers** as names.
4. **Changes to one's own account** are in the list too, with a way to the right page.
5. **"Take a spare away"** on the page, with the command.
6. **"Join again"** after the call has ended, with the microphone off.
