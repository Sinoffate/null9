# Screens for club nights and channel backgrounds

**Status:** Proposals ([#654](https://github.com/Sinoffate/null9/issues/654)). The project owner agreed to the
[plan](../plans/club-nights-and-backgrounds.md), and has not seen these screens yet. Where things are found
comes from [the map](where-things-go.md). What the screens added is listed under [beyond the plan](#beyond-the-plan).

They stand in the order in which the owner wants them reviewed and shipped. [Patch
day](patch-day-screens.md) has a page of its own, and the two new interfaces are drawn with their own issues.

The rules from [game nights](game-night-screens.md) hold here too: nobody is put into anything, nothing covers
the call's buttons, "Encrypted" or a warning, and what the server can read, the app says.

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Spots | "Ask for players" and "Plan an event", the part "Spots" | The same |
| Game club | "Games" above the channels, the tab "Club" | The same |
| Prediction | "Activities", "Play". Without a call, "Activities" beside the preview of the own stream | "More", "Activities" |
| Background of a channel | "Channel settings" for whoever manages it. The menu of the channel, to hide or report it | The same |
| Run timer | "Activities", "For the evening", or beside the preview of the own stream | "More", "Activities" |

![A prediction, bingo, reactions, a counter and a run timer on one stream](desktop-run-timer-stream.png)

- **Everything has its place on a stream at once.** The counter and the run timer share the corner that the
  streamer picked. Reactions float up at the other side. The prediction is the open block above the chat,
  and bingo is a line below it. A press on that line swaps the two.
- **A warning about the stream wins.** The corner is empty while the picture is stopped or covered.
- **On an older server** the entries are not there.

## Who plays what

For [#866](https://github.com/Sinoffate/null9/issues/866). It needs [#551](https://github.com/Sinoffate/null9/issues/551) and [#552](https://github.com/Sinoffate/null9/issues/552).

![An ask for players with four spots, one of them open](desktop-spots.png)

- **A spot is a name and a number,** such as "Healer, 2". An open one has a dashed border, "0 of 1" and "Take it".
- **"Take it" counts as "I'm in".** A press on another open spot moves the person there. "I can't make it" gives the spot back.
- **Without spots** the card stays as it was, with its pictures in one row.

![Asking for players, with a saved set of spots](desktop-spots-ask.png)

- **"Add spots"** stands beside "How many play", and takes its place once pressed. The number of players is then
  the sum of the spots, up to 25. A spot that anyone can take is one more line, such as "Anyone".
- **A game has up to 10 kinds of spots.** A name has up to 30 characters.
- **Whoever asks takes a spot too,** and picks it here.
- **"Save these spots…"** keeps the set for this game on this server, up to 5 for each game. Everyone who may ask for
  players sees them for that game, and can delete them.

![An event with spots](desktop-spots-event.png)

- **In an event** someone can also come without a spot. An event has no limit, so "I'm coming" always works.
- **The reminder** says which spot the person has.

![A spot taken, someone faster, full, standing by, an open spot, changing, saving, started, without the permission, and no connection](desktop-spots-states.png)

- **The server decides who was first** for the last spot. The other person reads who has it, and what is still open.
- **"Stand by"** is for one spot or for any. When it opens, everyone who stands by for it is told at once,
  and the first press takes it. It is held for nobody, because someone who sleeps would block it.
- **Whoever asked can change the spots,** but not below the people who already have one. They can't
  take a spot from someone either.
- A screen reader reads "Driller, 0 of 1, open". What others take is not read out.

| From | What |
| --- | --- |
| The server | The spots of an ask or an event, who has which one, who stands by, live |
| | A yes or a refusal for each press, and the notification when a spot opens |
| | The saved sets for each game |

## Game club

For [#655](https://github.com/Sinoffate/null9/issues/655).

![The club, with the bar of the group and its parts](desktop-club.png)

- **The bar is for the whole group,** in ten steps, with words such as "about halfway". It never goes with a number
  of people who are not there yet.
- **The box before a part** says "I have finished it". Only the person themselves can press it, and nothing is
  announced. Another press takes it back.
- **Below a part** stands who has finished it, if they share that. A part where nobody does has no such line.
- **"Share how far I am" is off at first.** It decides whether the own name shows at a part. Others see what someone
  finished, and never what they did not.
- **Not sharing hides the name, and not everything.** The bar still counts people who don't share, once there are two of them. So
  others can work out how far these are together, above all another one who doesn't share, and a full bar means that
  everyone has finished. The app says so before joining and at the switch, on a computer and on Android.
- **There is no date, no reminder and no order of people.** "Who plays along" is a list of names and says nothing else.

![The talk about one part](desktop-club-talk.png)

- **A talk is a thread** in the text channel that the club belongs to. Whoever can read that channel can see and join the club.
- **"Finished" opens the talk of that part.** The talks after it stay closed.
- **What was written before joining** can be read as well.

![Starting a club](desktop-club-make.png)

- **From 1 to 30 parts.** Their names can be read by everyone from the start, and the window says so. An empty
  name is just "Part 4".
- **Who may start one:** people who may make events.

![A closed talk, opened anyway, finished, before joining, sharing, left out of the bar, notifications, leaving, ending, changing, nothing there, and failures](desktop-club-states.png)

- **"Open anyway" is always there.** Closing a talk stops slips and hides no secrets, and the club's page says that.
  Nobody learns that someone pressed it. Writing in the talk shows it, of course.
- **The text and the part of a closed talk show nowhere:** not in notifications, "Catch up", the search, the pins, a link or a
  reply. There is only a line that says there is a message. So a search for a word can tell that it is in some closed talk.
  That is fine, because everyone may open the talk.
- **In a group of fewer than 4,** people who don't share are left out of the bar. So is the only one who doesn't share in a
  larger group. Their own page says so, with the reason. The server says whether someone counts.
- **Leaving** deletes what the server knows about how far the person is. Ending the club deletes it for everyone.
- **After the end,** the talks stay as threads that open only with a press.

| From | What |
| --- | --- |
| The server | The club, its parts and talks, for people who can read the channel |
| | Who finished which part, only for people who share it. The person's own marks, only for themselves |
| | The bar in ten steps, and nothing that it was made from |
| | Notifications without the part and the text, for everyone who has not finished it |

## Friendly predictions

For [#867](https://github.com/Sinoffate/null9/issues/867). They need the [rounds](../plans/more-game-nights.md#one-shared-part-rounds).

![Asking for a prediction](desktop-prediction-make.png)

- **A question with 2 to 6 answers,** which closes after a time or when the person says so.
- **"Also for my stream"** is there only while the person streams. Everyone who watches can then guess, also
  without being in the call.
- **The window says that whoever asks can't guess,** and to ask a person first if it is about them.

![Guessing in a call](desktop-prediction.png)

- **An answer, points and "Guess".** Until it closes, it can be changed. Nobody sees what others chose, also not the
  person who asked. Everyone sees how many have guessed.
- **100 points for each evening,** on each server. A new day starts at 6 in the morning, by the server's clock.
- **The card stands above the people.** Beside something large it is a sign in the row, and a press opens it.

![The end, with the points and the list of the evening](desktop-prediction-result.png)

- **All points go to those who were right,** in the proportion of what each put in. Parts of a point are rounded
  down, but nobody who was right gets less than they put in.
- **"Best guesses this evening"** has the names of people who guessed at least once in this channel, for those who took part. It
  says what each won or lost here, such as "+25", and not what they have left. That would hint at guesses in channels
  that a reader can't see. It is gone the next day.
- **After it closed,** everyone sees how many points and people stand on each answer, and no names. In a small
  group, the list of the evening can still tell who was right.

![A prediction beside a stream](desktop-prediction-stream.png)

![Someone who streams without a call](desktop-own-stream-activities.png)

- **Without a call,** "Activities" stands beside the preview of the own stream, with only what a stream can have.
- **Someone who watches reads before the first guess** that their name will be in the list of the evening.
- **The person who streams** says what happened in the same block, beside their own preview.

![After guessing, for whoever asked, closed, wrong, nobody right, called off, no points, too late, someone gone, the sign, without the permission, no connection, and a new day](desktop-prediction-states.png)

- **Someone without points can still guess.** Nobody has to sit out the evening.
- **Everyone gets their points back** if nobody was right, if those who were right put in no points, if it was called off,
  if the stream ended, or if it was still running at 6 in the morning.
- **If the person who asked is gone** after it closed, they have 10 minutes to come back. Then the points go back. The same
  holds while it is open, if only they can close it.
- **No sound, no red and no confetti** for points. A win is a sentence.

| From | What |
| --- | --- |
| The server | The question, the answers, when it closes, and how many have guessed |
| | What each person chose, only for themselves. The sums for each answer, only after it closed |
| | The points of this evening, kept only until the next morning |
| | Whether someone may guess: in the call, or watching the stream, and may write in the channel |

## A background for each channel

For [#657](https://github.com/Sinoffate/null9/issues/657).

![A picture behind the messages of a channel](desktop-channel-background.png)

![Choosing one](desktop-background-pick.png)

- **One of the app's ten drawings, or an own picture.** A drawing takes the colors of each person's theme, so
  it fits everyone.
- **It takes the place of the backdrop** of the person's own theme, in this channel only. The channel list and the
  call panel keep theirs.
- **The preview** shows it in the own theme. Each app decides by itself how much of a picture shows, as with the
  [pictures of a theme](main-screens.md#pictures-of-your-own), so that text keeps its contrast.
- **Nothing is sent before "Save".**

![Hiding or reporting it, in the menu of the channel](desktop-background-menu.png)

- **The menu opens** with a right click or a long press on the channel, in the list or on its name at the top of the page.
  Whoever wants a picture gone is looking at the page.
- **"Hide the background here"** is for one channel, on this device. For all channels there is a switch on the page
  "Look", under "What others may show you". Nobody is told of either.
- **"Report the background…"** is there only for a picture. It works like
  [any other report](moderation-screens.md#reporting-something).

![In the settings, sending, a wrong file, a light theme, a warning, waiting pictures, the page "Look", more contrast, reporting, the log, and failures](desktop-background-states.png)

- **"Load pictures by themselves" off:** a line above the messages offers to load it. A drawing needs no loading.
- **More contrast:** none show, and the switch says why.
- **It could not be loaded:** the own backdrop shows, and no message says so. The app tries again the next time.
- **A warning, a question and an error** have a solid ground of their own, above the background.
- **Without the permission to manage the channel,** the settings don't have the entry.

| From | What |
| --- | --- |
| The server | The name of a drawing, or the picture, only for people who can see the channel |
| | The same checks for the picture as in a shared theme, and at most 1 MB |
| | An entry in the log for each change |
| The device | Where the person hid it |

## Shared run timer

For [#656](https://github.com/Sinoffate/null9/issues/656).

![The timer for everyone in the call](desktop-run-timer.png)

![The same for the runner](desktop-run-timer-own.png)

- **Each split** has its time. Behind it stands how far ahead or behind the runner was, with a plus or a minus, so that it does not
  depend on a color. Splits that are still to come show the best time, in gray.
- **"Last split +1.4"** stays beside the large time until the next one.
- **Numbers have equal widths,** so nothing jumps. Others see tenths of a second as well.
- A screen reader hears each split once, such as "The long bridge, 9 minutes 48, 1.4 seconds behind". The running
  time is read only when asked.

![Setting up a run](desktop-run-timer-make.png)

- **Runs, splits and best times stay on this device.** The window says so. The names of the splits and the times
  go through the server while the timer is open, and are not kept.
- **Hotkeys:** one key starts and then splits, one takes back a split, one stops. None is set at first. They
  work while a game is in front, as for [counters](pet-and-counter-screens.md#the-windows-of-a-counter).
- **From 0 to 50 splits.** With none it is a stopwatch.

![A race of three](desktop-run-timer-race.png)

- **In a race** each person has a timer and hotkeys of their own. All start at one moment by the server's clock,
  after everyone pressed "Ready".
- **The number** is the time to the next person, at the last split that both have.

![Not started, a new best, stopped, posted, for OBS, the menu, no connection, someone gone, a sign, a race, hotkeys, without the permission, and deleting](desktop-run-timer-states.png)

- **The runner's computer measures.** The others can see it a moment late, and the final time is the same for all.
- **Without a connection** the runner's timer goes on. For the others it turns gray and says that it waits.
- **"Post in a channel…"** sends the final time and the splits as a message. Null9 checks no run.
- **The window for OBS** has one plain color around it. It shows nothing but the timer, and stays open until it is closed.
- **One timer is open in a channel at a time,** or one race.
- **The runner's own timer is built,** with two things that the drawings don't have: "Go on" takes back a stop
  by mistake, and closing the timer asks first while the run goes on. The window for setting it up
  says "Only you see the timer" until others can.

| From | What |
| --- | --- |
| The runner's device | The start, each split, each undo and the end, with the times that it measured |
| The server | Hands these on to people in the call and people who watch, and keeps nothing afterwards |
| | One moment to start a race, by its own clock |

## On Android

![Asking with spots, the card, an event, and notifications](android-spots.png)

![The club, a closed talk, an open one, sharing, and starting a club](android-club.png)

![Asking for a prediction, in a call, on a stream, and the end](android-prediction.png)

![A channel with a picture, choosing one, the menu, and a picture that waits](android-background.png)

![The run timer in a call, for the runner, on a stream, and a race](android-run-timer.png)

- **Everything is there** except hotkeys and the window for OBS, which a phone has no use for. The runner has
  a large "Split" instead.
- **Beside a stream,** an open prediction takes the place of the chat, as a bingo card does, and the picture stays above it.
- **The menu of a channel** opens with a long press on its name at the top, because the list is not in view there.
- **Who finished a part** of the club is on the page of that part.
- **On the locked screen** a mention from a closed talk names only the club.

## In the other interfaces

"Activities" and the signs are one list each in the code, so every interface gets both entries without new work.
The club opens in the normal view, with the usual way back. An interface that draws its own scene behind the messages
leaves out the background of a channel. The command line gets `/predict`, `/club` and `/run`.

## Beyond the plan

These points came up while drawing. They are proposals by `ux-engineer`, and the owner has not seen them.

1. **An open spot goes to the first who presses,** also among those who stand by.
2. **Everyone who may ask for players can save and delete sets of spots.**
3. **The bar of the club has ten steps and no exact number.** If only one person in the group doesn't share, they are left out of
   it, whatever the size of the group. Otherwise the others could work out how far that person is. The plan
   leaves them out only in a group of fewer than 4. With two such people, each can still work out how far the other is, and
   the app says so.
4. **The names of parts are not hidden,** so the window asks for names that give nothing away.
5. **Someone without points can still guess,** and nobody who was right gets less back than they put in.
6. **After 10 minutes without the person who asked,** the points of a prediction go back.
7. **A background replaces the person's own backdrop** in that channel.
8. **Only one run timer or race in a channel,** and the server keeps nothing of a run that nobody posted.
