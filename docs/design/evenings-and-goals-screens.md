# Screens for full teams, goals, and one press for game night

**Status:** Proposals ([#956](https://github.com/Sinoffate/null9/issues/956)). The project owner agreed to the
[plan](../plans/evenings-and-goals.md), and has not seen these screens yet. Where things are found comes from
[the map](where-things-go.md). What the screens added is listed under [beyond the plan](#beyond-the-plan).

The rules from [game nights](game-night-screens.md) hold here too: nobody is put into anything, nothing covers the
call's buttons, "Encrypted" or a warning, and what the server can read, the app says.

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Waiting list | "Activities", "Split into teams", the tab "Waiting list". While it runs, a sign in the call | "More", "Activities" |
| Goal of the week | A card in the channel, and "Kept here" in the tab with the counters. A new one from the plus, "Keep in this channel" | The same |
| One press for game night | "Your evenings" at the top of "Activities". "Save this as an evening…" at its bottom | "More", "Activities" |

- **On an older server** the waiting list and the goal are not there. A saved evening leaves out what the server doesn't know.

## Waiting list for a full team

For [#957](https://github.com/Sinoffate/null9/issues/957).

![The waiting list, beside the teams](desktop-waiting.png)

- **Two numbers:** how many can play, and how many change after a round.
- **"Goes out next" and "Comes in next"** say beforehand what "Round over" will do, in words and with an arrow.
- **Who pressed last** stands below, with "Take it back" for that one step.
- **The sign in the call** says "Next in: Ben". It is yellow only for Ben, and a press opens this window.

![It is the own turn, while reading another channel](desktop-waiting-turn.png)

- **Whoever comes in is asked** with "I'm in" and "Not now". In the app that is a question in the call panel, above the buttons. When something else is in
  front, it is a notification. Nobody is moved or unmuted.

![Before it starts, asked to join, the order, nobody waits, the signs, after a round, pressed twice, the notification, no answer, not now, sitting out, someone left, the whole team, not on the list, without the permission, outside of the call, failed, no connection, ending it, and from an ask for players](desktop-waiting-states.png)

- **Everyone joins by themselves.** The first who join play, and the others wait in the order in which they joined.
- **"Not now"** holds until the person presses "I'm back". Their place stays.
- **While someone hasn't answered,** anyone who plays can take the next person instead. That also works when they said yes and then left the call.
- **Two presses at the same moment** count once. The second person reads who was first.
- **In the call, but not on the list:** the list can be read, and "Put me on it" is there. "Round over" is not.
- **Taking part needs the permission to write in the channel.** "Not now" and leaving the list never do.
- **Outside of the call,** who plays and who waits stands below the button that joins it.
- **In big screen mode** the own turn is a message above the page, because that has no call panel.

| From | What |
| --- | --- |
| The server | Who plays, for how many rounds in a row, who waits in which order, and who sits out, live, for everyone who can see the channel |
| | Who pressed last and when, and whether it can be taken back |
| | That it is this person's turn, only for them |

## Goal of the week

For [#958](https://github.com/Sinoffate/null9/issues/958).

![Two goals in "Kept here", and a card in the channel](desktop-goal.png)

- **Together:** one large number, a bar, "+1" and "Add more…". Each person sees their own part and never who else added how much.
- **Each alone:** "Done" and "On the way" have the faces of those who said so. A second press on the same button takes it back.
- **Nothing says who is behind.** There is no list, number or hint of people who said nothing, and no "3 of 7".

![Setting a goal](desktop-goal-make.png)

- **The window says** who sees what people said, and when it is deleted.

![Before saying anything, done, nobody yet, adding more, reached, the last messages, the menu, changing it, changed, three goals, without the permission, none, not saved, an older app, and the names of the tab](desktop-goal-states.png)

- **The last message** comes once, at 20:00 on the last day where the person is who set the goal. It says "You reached it together: 104", "Together you got
  to 62" or "3 people did it". If nobody was done, it says only that the goal is over. It names nobody. "Same goal for next week" is there for everyone who
  may write in the channel.
- **Changing it:** only whoever set a goal can change its words, because they stand under that person's name. Someone with `manage_messages` can change
  the number and the last day, end it, and delete it.
- **New words for a goal that each person reaches alone** take away who said what, because they said it about the old words. The window says so before it is saved.
- **The tab** is "Counters", "Goals" or "Counters and goals", by what is there. The long name fits in the panel beside "Pins", "Files" and "Tasks" if each tab has
  8 pixels at its sides. With "Decisions" too, or with larger text, it is in "More", and its name stands above the goals.

| From | What |
| --- | --- |
| The app that sets it | The moment when the goal ends |
| The server | The goal, who set it, who changed it last and what it was before, live, for people who can see the channel |
| | The shared number, and the own part only to each person |
| | Who said "On the way" or "Done", and nothing about the others |
| | Whether this person may change its words, or only the rest |

## One press for game night

For [#959](https://github.com/Sinoffate/null9/issues/959).

![The saved evenings at the top of "Activities"](desktop-evening.png)

- **Without a saved evening,** only the line at the bottom is there.

![The steps, before they start](desktop-evening-start.png)

- **A press on an evening shows its steps first.** Each can be left out this time, and is back the next time.
- **What can't run is named,** with the reason: it isn't allowed here, it runs already, or someone else's is open.

![An evening while it runs](desktop-evening-run.png)

- **Only the person who started it sees this card.** The others see the ready check, the teams and the timer, as if each was pressed by hand.
- **After a ready check** the next step waits for everyone, or for "Go on". If someone didn't answer after 2 minutes, it
  still waits for the person.
- **"Stop"** ends the rest. What already runs stays, and has its own way to end.

![Saving what runs now](desktop-evening-save.png)

- **It begins with what runs in the call.** With nothing running, it begins empty.
- **The only steps** are the line of what is going on, a mood, a ready check, teams and a timer. The list has no step that opens a microphone, shares, records, writes a message or starts a program.

![Nothing saved, the steps to pick, the menus, left out, nothing left, someone not ready, teams, a step that failed, the end, stopped, left the call, an event, and someone who may only listen](desktop-evening-states.png)

- **Splitting into teams** opens its own window, and waits for "Split up". So nobody is moved by the first press, and whoever shares a screen is asked as always.
- **When one's own event starts,** the app offers the evening that was chosen for it. That opens the steps, and starts nothing.

| From | What |
| --- | --- |
| The device | The saved evenings. With settings on all devices, they go along |
| The server | Nothing new. Each step is checked as if it was pressed by hand |

## On Android

![The sign in a call, the list, the own turn, and the notification](android-waiting.png)

![The card, in "Kept here", setting a goal, and the last day](android-goal.png)

![In "Activities", before it starts, while it runs, and saving one](android-evening.png)

- **Everything is there.** In the waiting list, the two numbers stand below the people, so that "Round over" and who is next are in view.
- **The notification of a turn** has both answers, also on the locked screen, and names only the channel.
- **Each page that is opened from a call** keeps mute, deafen and leave at the bottom.

## In the other interfaces

"Activities" and the signs are one list each in the code, so every interface gets them without new work. The goal is a card in the chat, as polls are.
The command line gets `/round`, `/goal` and `/evening`.

## Beyond the plan

These points came up while drawing. They are proposals by `ux-engineer`, and the owner has not seen them.

1. **Starting a waiting list puts only the starter on it.** The others get a question in the call panel.
2. **If fewer wait than should change,** only that many change. If nobody waits, the round counts and nobody changes.
3. **Someone who left the call** is passed over, and has the place again when they come back within 10 minutes. After that they are off the list.
4. **Anyone on the list can end it.**
5. **A shared number can go past its goal,** and the goal stays open until its last day.
6. **Nobody sees who added how much,** because that would be a ranking.
7. **Only the person who set a goal can change its words,** and new words take away what people said about the old ones. This came from building the server part.
8. **A saved evening is chosen for an event by hand.** Without that, no event offers one.
