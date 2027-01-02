# Screens for game nights

**Status:** Proposals for release 0.5.1
([#550](https://github.com/Sinoffate/null9/issues/550) and
[#565](https://github.com/Sinoffate/null9/issues/565)). The project owner has been sent the first
ones and has not answered yet. What each part does comes from the plan in
[pull request 549](https://github.com/Sinoffate/null9/pull/549). The
[ready check](#ready-check) and the [wheel](#wheel) come from
[pull request 562](https://github.com/Sinoffate/null9/pull/562), which the project owner agreed to. What
the screens added to it is listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and
[messages and cameras](social-screens.md) hold here too.

## Rules for these screens

- **Nobody is put into a call.** Someone who said "I'm in" or "I'm coming" gets a button to join.
  Only the team splitter moves people, and it takes the permission to move members.
- **A yes is easy to take back,** in the same place, without a question or a reason.
- **Say it in words.** Full, started, ended and called off are never shown by a color alone.
- **Times are always in the reader's own time zone.** A time that is not today has its day beside
  it.
- **On an older server,** none of these buttons are there.

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Ask for players | The plus in the message box, "Ask for players" | The same |
| Game night vote | The plus, "Plan a game night", or "Start a vote" on an empty page of events | The plus, or the page of events |
| Events | "Events" above the channels, below "Threads", with when the next one starts | The same |
| Ready check, wheel, teams and timer | "Activities" at the bottom of a call's page | "More" on the page of the call, then "Activities" |

"Events" is there for everyone. Someone who may not plan events has neither "Plan a game night"
nor "Plan an event".

![The window "Activities" of a call](desktop-activities-menu.png)

- **One button for all four,** so that the row stays short when more are added. They stand under
  "For the evening". Later releases add the groups "Play" and "Together". The full list is in the map of
  where things go, in [#675](https://github.com/Sinoffate/null9/pull/675). A group without entries is
  not shown.
- **On Android** "Activities" is a sheet with the same groups.
- **On Android the call bar always stays,** below each sheet and each page that opens from a call, so
  that mute, deafen and leave are in reach. The buttons of the page stand above it.
- **While a ready check or a wheel is going on,** the entries for both are disabled, with "Mako's
  ready check is still open" as the reason. The server allows one of them at a time in a channel.
  Teams and the timer are separate and stay available.
- Someone who is alone in the call has "Ready check" and "Split into teams" disabled, with "You are the
  only one here".

## Asking for players

For [#551](https://github.com/Sinoffate/null9/issues/551).

![Asking who is up for a game](desktop-players-ask.png)

- **The game** can be any name of up to 100 characters. "Games that people here have in common"
  appears only with the
  [shared game list](https://github.com/Sinoffate/null9/issues/539), and only if there are any. The
  app does not have it there yet.
- **How many play** counts the person who asks, from 2 to 25. It starts at 4, then at what was used
  last.
- **"At a time…"** takes a day and a time within the next 7 days. Anything later is an
  [event](#events).
- **The voice channel** is a new temporary one at first. Someone who may not make those picks one
  that exists. The new one has the game's name, and stands in the group of the text channel.
- What was typed stays until it is sent or thrown away, as for a poll.

![One that has started, and one that looks for a player](desktop-players.png)

- **"I'm in"** counts at once and takes a place. If someone else took the last place at the same
  moment, the card says "Someone was faster. It is full now".
- **Empty places** have a dashed border, and the number stands beside them. Above 8 people the
  card shows the first 8 pictures, "and 3 more", and the number. A press on the pictures opens
  the list with names.
- **Everyone who can read the channel can press it,** also someone who may not write there, as with a
  poll. Someone in a timeout, or who may not join voice, has the button disabled with the reason.

![The card just sent, partly full, full, started, ended and taken back](desktop-players-states.png)

| State | What the card says | Who can do what |
| --- | --- | --- |
| Just sent | "1 of 4", with three empty places | The person who asked can take it back. "Start" waits for a second person |
| Some are in | "3 of 4" | "I'm in", or "I can't make it". The person who asked has "Start with 3" |
| Full, for now | It starts at once | |
| Full, before its time | When the voice channel opens. It starts by itself then | "I can't make it" frees the place, and "Full" is disabled for others. The person who asked can start early |
| Its time has come, not full | "It is time. 3 of 4 are in" | The person who asked gets a notification and starts it or waits |
| Started | "It has started", when and where | "Join voice" for those who are in |
| Ended | "Not enough people came together" | Nothing |
| Taken back | "Mako took it back" | Nothing |

- **If the person who asked leaves the server** or deletes the account before it starts, it ends
  as if taken back.
- **The name of the voice channel** shows only to people who can see that channel.
- **A moderator** can delete the message like any other. The voice channel stays.

![The group is full, and Null9 asks whether to join](desktop-players-start.png)

- **When it starts,** everyone who is in gets a notification with "Join" and "Not now". While Null9
  is in front, it stands at the top right, takes no keyboard focus and stays for a minute. The card keeps "Join
  voice" after that.
- **"Join"** works like a press on the channel. The microphone then does what the person set for
  joining. Someone in another call reads which one they would leave.
- **"Do not disturb"** holds the notification back. The card still has the button.
- A screen reader reads the card as "Mako looks for players. Deep Rock Galactic, now. 3 of 4 are
  in: Mako, Tess, Orrin". People coming and going are not read out, only "It has started" for
  someone who is in.

![The menu for adding, asking, the card, and notifications on Android](android-players.png)

| From | What |
| --- | --- |
| The server | A message with the game, the number of places, the time, the channel and its state, live |
| | Who is in, in order, and a yes or a refusal with its reason for each press |
| | Whether this person could join the voice channel, or a new one in that group, before they press "I'm in". The card gives nobody a permission |
| | A text for older apps |

## Events

For [#552](https://github.com/Sinoffate/null9/issues/552).

![The events of a server](desktop-events.png)

- **The page** has "Today" and "Later", with the next one first. An event that runs stands at the
  top, with "Join voice". It leaves the page 4 hours after its start, or at its end if it has one.
- **"I'm coming"** is the only answer. Another press on "You're coming" takes it back. There is no
  "no", because nobody has to explain why they stay away.
- **The pictures** open the list of who comes. People see it if they can see the event.
- **"Events" in the channel list** shows when the next one starts that this person said yes to, or
  nothing. It has no yellow number, because a new event is not a message to them.
- **The menu** has "Copy a link", and for whoever planned it or may plan events "Change…" and
  "Call it off…". Calling off asks first, and says how many people will be told.
- **The card in a text channel** has the same menu. "Take it out of this channel" is there too, for
  whoever may change the event or manage messages there. The event stays then. A line sets it apart
  from "Call it off…", which is last.

![Planning an event](desktop-event-make.png)

- **"Ends"** is offered below "Starts" once a press on "Add an end" asks for it. Most game nights have
  none.
- **"Tell people in"** posts the event as a message in a text channel, or says "Nobody". It offers
  only channels in which the person may write.
- **Someone who can read that channel but not see the voice channel** gets nothing at all: no
  message, no gap, no unread sign, and nothing in the search or the pins. A placeholder would
  tell them that hidden events exist, and when. `security-engineer` asked for this in
  [#558](https://github.com/Sinoffate/null9/pull/558).
- **A time that has passed** is said below the field, and "Plan it" is off.

![An event in a channel, one that runs, one that moved, one called off, and an empty page](desktop-event-states.png)

- **A change of the time** tells everyone who comes, with the old and the new time. They stay on
  the list and can take it back from the notification. Other changes tell nobody.
- **The reminder** comes 15 minutes before, once, on every device. The notification has "Open" and
  "No reminder", which turns it off for this event. For all events, the switch is on the page
  "Notifications" in the settings. At the start itself nothing comes.
- **Not loaded:** "The events could not be loaded", with "Try again".

**As built, so far:**

- A press on an event opens its own page on a computer too, with the words about it, the reminder
  and everyone who comes. On the page of events itself there would be no room for them.
- "Tell people in" puts a card between the messages of a text channel, and the card is not a message.
  Search, pins and notifications then can't give it to someone who may not see the event. So nobody
  can answer it, react to it or pin it. It makes the channel unread, and goes when the event is
  over. Whoever may manage messages there can take it out of the channel.
- "Start a vote" on the empty page opens the window of a [game night vote](#game-night-vote). Once
  something is planned, "A game night…" in the menu "Plan" does the same.
- "Copy a link" is not there, because Null9 opens no links to its own pages yet.
- The end has its own day, so that something can last a whole weekend, up to 7 days.
- An event is only for voice channels that stay. A temporary one could be gone before it.
- The notification about a new time has "Not coming", which takes the yes back. On a locked phone
  a notification says "News about an event" and has no buttons.
- A reminder waits until streamer mode ends, unless the event has started by then.

![The events, one event, planning one, and an empty page on Android](android-events.png)

| From | What |
| --- | --- |
| The server | The events that the person can see, with title, start, end, channel, words and who comes, live |
| | Whether someone may see the event, checked by the server for the page, the message, the search, the pins and the notifications |
| | A permission to plan events |
| | A reminder that comes once, also after a restart |
| | The old time together with the new one |

## Game night vote

For [#553](https://github.com/Sinoffate/null9/issues/553). It takes the permission to plan events,
because it ends in one.

![Starting a game night vote](desktop-vote-make.png)

- One to 10 games and one to 10 times, with at least two of one kind. So a group that knows the
  game can vote on the time alone, and the card then has that part only, with the game as its
  title.
- **The vote has to end before the first time.** The app offers only ends that do, and says so
  below the field if a time is added that is too early.
- On Android it has two steps, so that everything fits above the keyboard.

![Voting on games and times](desktop-vote.png)

- It works like [a poll](social-screens.md#polls) with several choices: a press chooses, and
  another takes it back. A tick and a border show the person's own choices.
- Whoever made it can end it early from the menu of the message.

![The result, a tie, no result, and what others see](desktop-vote-states.png)

- **The winner** becomes an event with the game as its title, and the card shows it. Everyone who
  voted gets one notification with the result and "I'm coming".
- **Someone who can't see the voice channel** can vote, because the vote is a message to everyone
  in that text channel. Afterwards they read the game and the time that won, without the voice
  channel, the event and "I'm coming". The notification leaves them out too.
- **Nobody is put down as coming** because of their vote. Each person still says so.
- **A tie** waits for the person who made the vote. They get a notification and choose on the card.
  Others see that it waits, and for whom. If games and times both have a tie, both are asked.
- **If nobody decides** before the earliest of the times in the tie, there is no event, and the
  card says so. The same happens if that person is gone.
- **No votes** for games or for times: no event.

**As built:**

- "Plan a game night" is in the plus beside the message box. From the page of events the window also
  asks in which text channel, and then shows the vote there.
- A vote can end at the next quarter of an hour that is offered, a full hour, 18:00 on each day, or an
  hour before the first time. It starts with 18:00 tomorrow, if that is early enough.
- If games and times both have a tie, "Plan it" sends both choices together. With one tie, a press on
  the game or the time is enough.
- The card says until when the person has to decide.
- During a timeout, the games and times are off, and the card says until when.
- What someone filled in stays when they close the window, until they start the vote or the app ends.

![Games and times, the end, voting and the result on Android](android-vote.png)

| From | What |
| --- | --- |
| The server | A message with two lists of answers, the channel and the end, and votes as for a poll |
| | The result, or who has to decide between what |
| | The event that came from it |

## Teams

For [#554](https://github.com/Sinoffate/null9/issues/554).

![Splitting a call into teams](desktop-teams.png)

- **"Split into teams"** opens the window with everyone already shuffled. From 2 to 8 teams, never more than
  there are people. Nothing happens in the call before "Split up".
- **Moving someone between teams** works by dragging. With the keyboard, the arrow keys move the
  selected person to the next team. On Android, a tap on a person opens "Move to Team 2" and the
  others as a menu, next to dragging by the handle.
- **"Stays in Workshop"** is for people who only watch or run the game. Shuffling again leaves them
  there.
- **Someone who joins or leaves** the call while the window is open appears under "Stays in
  Workshop", or goes away. Nothing else moves.
- **"Show everyone"** shows the teams to the people in the call, and moves nobody.

![After the split, seen by someone who can bring everyone back](desktop-teams-split.png)

- **Each team** gets a temporary channel, which stands below the one it was split from.
- **"Bring everyone back"** stands above the call in every team's channel and in the first one, for
  everyone who may move members. It works at once and asks nothing, because everyone can go back
  to their team by a press on it.
- **It says who is missing:** who has not answered, and who could not be moved.
- **When a team's channel is empty** it stays while the call is split, so that people can come back
  after a lost connection. Once everyone is brought back, the channels are gone. The same happens
  5 minutes after the last team's channel got empty.

![Without the permission, showing the teams, the question, arriving and coming back](desktop-teams-states.png)

- **Without the permission to move members** the window says so at the top, and "Show everyone" is
  the main button. "Split up" is not there.
- **Someone who shares a screen or streams** is asked, with "Stay here" as the first choice.
  Without an answer within a minute they stay, and "Split into teams" can move them later. Someone with only
  a camera on is moved, and the camera goes off, as after
  [any other move](social-screens.md#when-the-camera-goes-off-by-itself).
- **Arriving muted** follows the rule for [every move by someone
  else](permission-screens.md#when-it-happens-to-you). No microphone turns on by itself.
  Holding the button to talk works right away.
- **Coming back** says how many came, and who is elsewhere now. Someone who shares in a team's
  channel is asked again.
- A screen reader says "Mako split the call. You are in Team 1, and muted", and in the window
  "Tess, Team 2, 1 of 2, shares a screen".

![Activities in a call, splitting, arriving and bringing back on Android](android-teams.png)

| From | What |
| --- | --- |
| The server | One request for the whole split, checked for each person on both channels, with an answer for each |
| | Which channels are teams of which, and who came from where, kept over a restart |
| | The question to people who share, and their answer |
| | Teams that are only shown, live, for the people in the call |

## Timer

For [#555](https://github.com/Sinoffate/null9/issues/555).

![Starting a timer](desktop-timer-start.png)

- From 1 minute to 4 hours. "Repeat" starts turned off, and adds the break and 2 to 20 rounds. The
  break can be "None".
- The window says when all of it ends. "Start" is one press away, because 15 minutes are chosen at
  first, and then what was used last.
- **One for each voice channel.** While one runs, "Start a timer" is disabled, with who started it.

![A timer in a call, opened](desktop-timer.png)

- **In the call** it is one small sign above the people, with the ring, the time left and the round. The
  numbers have equal width, so that nothing jumps. Counters, music and raised hands join it in the same
  row in later releases, as the map in [#675](https://github.com/Sinoffate/null9/pull/675) says.
- **A press on the sign** opens who started it, when all of it ends, the switch for the sound, and "Stop
  the timer" for those who may. On Android this is a sheet above the call bar.
- **Beside a shared screen** the row stands above the screen, and never on it.
- **On every other page** the call panel has it as a line.
- **People outside the call** don't see it.

![For others, in a break, at the end, with teams and without a connection](desktop-timer-states.png)

- **"Stop the timer"** is there only for the person who started it and for those who may move members. It
  works at once. The others read "Mako stopped the timer".
- **The sound at the end** is short and comes from each app, never through the call. The switch
  turns it off on this device, for all timers. It is also in the settings, with the other sounds. Someone who is deafened doesn't hear it. The notification for "Time is up" comes only
  if Null9 is not in front.
- **Rounds and breaks** have two different sounds, and the ring changes its color.
- **At the end** the sign says "Time is up" for a minute. A press on it opens "Again", for the person who
  started it, and "Close".
- **No blinking and no red** at the end. With reduced motion the ring moves in steps.
- A screen reader hears "Mako started a timer, 15 minutes", "10 seconds left" and "Time is up". It
  can read the time left at any moment, and it is never announced each second.
- **When everyone has left the channel and its teams,** the timer ends.

![Starting, opened in a call, on another page and at the end on Android](android-timer.png)

| From | What |
| --- | --- |
| The server | What runs, who started it, and when each round and break ends, by its own clock |
| | Whether this person may stop it |
| | The same timer for the teams of a channel |

## Ready check

For [#566](https://github.com/Sinoffate/null9/issues/566).

![A ready check in a call](desktop-ready.png)

- **"Ready check"** starts at once, without a window. The person who asks counts as ready.
- **"I'm ready"** is one press. Another press on "You're ready" takes it back until the last person is
  ready.
- **Who is missing** is dimmed and has no tick, and "Waiting for Orrin and Vee" says it in words. Above
  12 people only those who are missing stand there, and the number.
- **People who come later** are added and asked. Those who leave go away, and the check doesn't
  wait for them. People who only watch a share are not asked.
- It stands above the people, below the row with the [timer](#timer). It is a card and not a sign,
  because it asks for an answer and is over after 2 minutes at most. Beside
  a shared screen it is one line above the screen, with the button.

### Answering from anywhere

![While reading a channel, the call panel asks](desktop-ready-elsewhere.png)

On other pages, the question stands in the call panel, between the signs and the buttons. The panel
grows upwards. So mute, deafen and leave stay in their place, and nothing covers "Encrypted" or a
warning. A warning about encryption comes before the question.

![A notification while a game is in front](desktop-ready-game.png)

- **A hotkey** answers without leaving the game. It does nothing while no check is open, and never
  touches the microphone. It is set on the page for hotkeys. None is set at first, because it could
  already mean something in a game. The card offers "Set a hotkey" until the person sets one or
  turns the offer off.
- **When Null9 is not in front,** a notification has the question, the person's own hotkey and "I'm
  ready". It goes away with the check. Windows can hold notifications back during a game, so a short
  sound comes too.
- **On Android,** the notification has the button, also on the locked screen. It has the
  channel's name and who asks, and nothing else. The one for the call stays as it is.
- **With "Do not disturb"** no notification comes. The sounds do, because they belong to the call, like
  those for joining.

### How a ready check ends

![After answering, for the person who asked, everyone ready, someone missing, ended early, and without a hotkey](desktop-ready-states.png)

- **Everyone is ready:** a second sound for all, and the card goes away after 10 seconds.
- **After 2 minutes:** "Orrin did not answer", or "Orrin and 3 others", for a minute. Nobody is
  marked, and no list is kept. "Ask again" starts a new one, for everyone in the call.
- **"End it"** is there for the person who asked and for those who may move members.
- **If the person who asked leaves,** the check goes on.
- **The sounds** come from each app and never go into the call. One switch in the settings, with the
  other sounds, turns both off. Someone who is deafened hears none.
- **A lost connection** of this device shows "Reconnecting" in place of the button. A restart of the
  server ends the check without a message.
- A screen reader says "Mako asks if you are ready", with the hotkey if there is one, then "Everyone
  is ready", or who was missing. Single answers are not read out.

![In a call, on another page, on the locked screen, and with someone missing, on Android](android-ready.png)

| From | What |
| --- | --- |
| The server | Who asked, who is asked, who is ready and when it ends, live, for the people in the call |
| | How it ended, and who was missing |
| | Whether this person may end it |
| | A line of text for older apps: "Mako asks if everyone is ready. Update Null9 to answer" |

## Wheel

For [#567](https://github.com/Sinoffate/null9/issues/567).

![Filling a wheel](desktop-wheel-make.png)

- **Entries** have up to 60 characters. Enter goes to the next one, and pasting several lines makes
  several. The list scrolls. "Spin" waits until there are two.
- **"People in Workshop"** and **"Games of a vote"** add to the list. The second offers the votes that
  the person can see, and is not there if there are none.
- **The same entry twice** is refused with "Already on the wheel", because it would count more than
  the others. Two people with the same name are two entries. Their usernames are added on the wheel
  and in the list, and the result shows the person's picture too.
- **Nobody sees anything before "Spin".** What was typed stays until it is thrown away or Null9
  closes.
- **The window says who can read the entries:** everyone in the channel, and whoever runs the server.
  It also says that nothing is stored.

![The wheel turns for everyone](desktop-wheel.png)

- **It turns for 5 seconds** and slows down on the entry that the server picked. The entry at the pointer
  stands beside it in words. Someone who comes in the middle sees the rest of it, and later the
  result.
- **Everyone in the call can start one.** Only the person who did, or someone who may move members, can
  spin it again or take it away for all.
- **Names on the wheel** are cut off if they don't fit, and are left out above 12 entries. The result is
  always written in full beside it. The colors mean nothing.
- **It stands above the people** and never on the call panel. On other pages, the panel says "The wheel
  turns" and then "The wheel chose Valheim" for 10 seconds. A press leads to it.
- **A short sound** comes when it lands, in each app, with a switch among the other sounds. There is no
  notification.

![The result, for others, with less motion, an order, many entries, and beside a shared screen](desktop-wheel-states.png)

- **"Take it out and spin again"** keeps a numbered list of what was chosen, so a group can make an
  order. The last entry is added without a spin, and "Copy the order" takes the button's place.
- **People who want less motion** see the result at once, by the setting of their system or of Null9.
  It says why nothing turned. They know it 5 seconds before the others.
- **Beside a shared screen** it is one line with "Show the wheel".
- **It goes away** when its owner closes it, when the call ends, or 10 minutes after the last spin.
  Everyone else can close it for themselves.
- A screen reader says "Mako spins a wheel with 6 entries", and then "The wheel chose Valheim". It does
  not read what passes the pointer. In the window, the wheel is a picture, and the list holds
  everything.

![Filling the wheel, turning, the result, and with less motion on Android](android-wheel.png)

| From | What |
| --- | --- |
| The server | The entries, the picked one, when the wheel started, and what was taken out, for the people in the call |
| | Whether this person may spin it again |
| | A refusal with its reason, for example if a ready check is open |
| | A line of text for older apps, with the result: "The wheel chose Valheim" |

## In the other interfaces

They need a way in and nothing new to look at. The cards and the page of events open in the normal
view, with the usual way back. "Activities" is one list for all of them, and each interface places
its button. The time left and "Are you ready?" stand where an interface shows the state of the call,
and "I'm ready" is one press away in each of them. The wheel opens in the normal view. The command
line gets `/players`, `/events`, `/teams` and `/wheel`, and each opens its window or page.
`/timer 15` and `/ready` start at once, and `/ready` also answers.

## Beyond the plan

These points came up while drawing. `planner` agreed on 2026-12-30, and the plan says the same.

1. **An ask for a later time waits for that time,** also when it is full. A temporary channel that
   opens seven hours early would be empty, and gone before anyone plays.
2. **The timer goes with the teams.** Otherwise a round's timer would be out of sight as soon as
   the call is split.
3. **Empty team channels stay** while the call is split, unlike other temporary ones.
4. **Everyone arrives in their team muted,** by the rule that holds today. In a game with many
   rounds that is one more press each time. An exception would need `security-engineer` to
   agree, and is not proposed here.
5. **One answer to an event,** and no "maybe".

For the ready check and the wheel, `planner` agreed to these the same day:

1. **A yes can be taken back** until everyone is ready.
2. **No hotkey is set at first,** and the card offers to set one.
3. **The same entry can't be on the wheel twice.**
