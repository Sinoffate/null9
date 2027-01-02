# Full teams, one press for the evening, and goals

Three more features that the project owner picked from the feature list on 1 January 2027.
The owner agreed to this
plan and its places the same day. The waiting list is built, and shows for people who try what comes later.
The rest is not. The
[rules for more game nights](more-game-nights.md#rules-for-all-of-them) hold here too.

| Feature | Size | Goes with | Needs first |
| --- | --- | --- | --- |
| [Waiting list for a full team](#waiting-list-for-a-full-team) | Small to medium | 0.5.1 Game night | The [team splitter](https://github.com/Sinoffate/null9/issues/554), whose window it shares |
| [Goal of the week](#goal-of-the-week) | Small to medium | 0.5.3 Memories | [Shared counters](https://github.com/Sinoffate/null9/issues/582), whose tab it shares |
| [One press for game night](#one-press-for-game-night) | Medium | 0.5.5 Sound | The activities that it starts |

## Where they go

These places are proposals, and `ux-engineer` agreed to them. They follow the [map of the app](../design/where-things-go.md).

| Feature | Place |
| --- | --- |
| Waiting list for a full team | A second tab, "Waiting list", in the window of "Split into teams". While it runs, a sign in the call says who is next |
| One press for game night | A line at the top of "Activities", once someone saved an evening |
| Goal of the week | "Kept here" of a text channel, in the tab with the counters, and a card in the channel. Made from the plus, in "Keep in this channel" |

## Waiting list for a full team

Seven people want to play, and the game takes five.

- **What it does:** someone says how many can play. Null9 shows who plays this round and who waits, in which order.
- **"Round over"** moves it on. Whoever played longest in a row goes to the end of the line, and the next one comes in. The
  group chooses how many change after each round, from one person to the whole team.
- **When it is your turn,** you get a notification, also when something else is in front. Nobody is moved,
  unmuted or put into a game.
- **Not now:** a person can sit out a round and keeps their place. If someone doesn't answer, anyone who plays can take
  the next one instead.
- **Everyone joins by themselves.** Someone who waits in "Ask for players" is offered a place in the line when the evening starts.
- **Who may press:** everyone on the list. The app shows who pressed, and the last step can be taken back.
- **The server keeps** the order, and deletes it 10 minutes after the call is empty. Someone who is out of the call for 10 minutes is
  taken off.
- **How it differs:** [who picks next](quiz-nights-and-reading.md#who-picks-next) remembers over many
  evenings who chose a game. The list of turns from [dice and tabletop](game-nights.md#dice-and-tabletop) is for turns within a game.
- **If the call is split into teams,** the list stays with the channel that was split. Teams have none of their own. Whoever is
  back within 10 minutes still has their place.
- **Left out:** noticing by itself that a round ended, scores, and choosing by skill.

## Goal of the week

- **What it does:** the group sets something to finish together in a text channel, with a last day. For example "Beat the
  second boss by Sunday".
- **Two kinds:** one number that everyone adds to, such as 100 rescued villagers, or a goal that each person reaches
  alone.
- **How far everyone is:** each person who wants to says so on the card: on the way, or done. Nothing is measured.
- **Nobody is behind.** Nothing lists who has said nothing. Nobody is reminded, and there is no ranking and
  no count of weeks in a row.
- **On the last day** a message says what the group reached, without the names of those who weren't done. One press sets the same
  goal for the next week.
- **Up to 3 goals at once** in a channel. Everyone who may write there can set one. Whoever set it, or someone with
  `manage_messages`, can change or end it. Only whoever set it can change its words, because they stand under that person's name. New words for
  a goal that each person reaches alone clear who said what.
- **The server keeps** what each person said until a week after the last day, or until they take it back, leave or delete their
  account. Then only the goal and the group's result stay.
- **How it differs:** the [game club](club-nights-and-backgrounds.md#game-club) is for one long game with talks without
  spoilers. A goal is small and over soon.
- **Left out:** progress from games, prizes, and goals for other people.

## One press for game night

- **What it does:** a person saves what they always do at the start of an evening, gives it a name, and runs it
  with one press in a call.
- **Steps at first:** the line of what is going on, a mood, a ready check, splitting into teams and a timer. More can
  join later.
- **Saving one is easy:** "Save this as an evening" begins with what is running in the call right now.
- **In order:** the steps run one after the other. After a ready check, the next ones wait until everyone is ready, or until the
  person presses "Go on".
- **Only what the person may do anyway.** The server checks each step as if it was pressed alone. A step that isn't
  allowed is left out, and the app says which one.
- **Others are asked as always.** Splitting into teams still asks whoever shares a screen before they are moved.
- **Before it starts,** one look shows the steps, and each can be left out this time. "Stop" ends the rest.
- **Never a step:** opening a microphone, sharing a screen, recording, writing messages, and starting
  programs.
- **It is kept on the device,** and with [settings on all devices](https://github.com/Sinoffate/null9/pull/556) on, on the others
  too. The server needs nothing new.
- **An event can suggest it:** when one's own event starts, the app offers the saved evening.
- **Left out:** running at a set time without a press, and sharing saved evenings with others.

## Order

| Task | Owner | Needs |
| --- | --- | --- |
| [#956](https://github.com/Sinoffate/null9/issues/956) Design the screens | `ux-engineer` | Nothing |
| [#957](https://github.com/Sinoffate/null9/issues/957) Waiting list | `software-engineer` | The team splitter and #956 for the app part |
| [#958](https://github.com/Sinoffate/null9/issues/958) Goal of the week | `software-engineer` | Shared counters and #956 for the app part |
| [#959](https://github.com/Sinoffate/null9/issues/959) One press for game night | `software-engineer` | The activities in the app, #956 |

The waiting list and the goal each need a server part of their own, in new files, and both can start at once. One press for game
night comes last, because it needs the activities in the app first. `ux-engineer` draws all three before their app parts.

## Not known yet

- **Nothing was tried.**
- **Whether groups change players** after each round or after each lost one. Both work with the same button.
