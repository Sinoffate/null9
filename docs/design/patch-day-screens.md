# Screens for patch day

**Status:** Proposals for release 0.5.2 ([#814](https://github.com/Sinoffate/null9/issues/814), a part of
[#654](https://github.com/Sinoffate/null9/issues/654)). The project owner agreed to the
[plan](../plans/club-nights-and-backgrounds.md#patch-day), and has not seen these screens yet. They follow the server's
part in [pull request 864](https://github.com/Sinoffate/null9/pull/864). What the screens added is listed under
[beyond the plan](#beyond-the-plan).

When a game that the group chose gets an update on Steam, a post in one channel says so. In the app this is
called **"Game news"**, because a game can also post everything that its maker announces.

## Rules for these screens

- **What comes from Steam was written by a stranger.** The title is plain text everywhere, also in a
  notification and for a screen reader.
- **The app never contacts Steam by itself,** not for a name, a picture or a preview. Only a press on the link does, in the
  person's browser.
- **Whoever turns it on or adds a game reads what Steam sees.**
- **A game in a channel that someone can't see** leaves no trace for them: no line, no number and no gap.

## Where to find them

| What | On a computer and on Android |
| --- | --- |
| The post | In the channel that was chosen, like a message |
| Choosing games | The server's settings, "Connections", "Game news" |
| The second way to it | "Post updates in a channel…" in the menu of a game on the [shelf](game-shelf-screens.md). It opens the same window with the name filled in |
| The host's part | The server's settings, "This machine", "Health" |

- **"Game news" is in the settings** for people who may manage the server, and only while the host has it on, or
  if there are games from before.
- **On an older server** none of this is there.

## The post

![News of a game in a channel](desktop-game-news.png)

- **It stands among the messages,** with a sign of its own in place of a picture of a person. The game's name is above the
  title. No role color, and no colored background: news is not a warning.
- **"Read it on Steam"** opens the browser. The address beside it says where it leads. It is often the page with all
  news of the game, so the button promises no single article.
- **It counts as unread like any message.** Only people who chose every message of the channel get a notification.
- **People can answer in a thread.** Nobody can edit or pin it, and those entries are not in its menu.

![A title with tricks in it, a wrong address, several at once, both menus, and the notification](desktop-game-news-post-states.png)

- **The app checks the address again,** even though the server did. Without `https`, or with another host than
  `store.steampowered.com` and `steamcommunity.com`, there is no button.
- **"Change game news…"** is there for people who may manage the server, and "Delete" for those who may delete messages.
- **An app that doesn't know such posts** shows "News about a game:" and the address, as the server writes it.
- A screen reader reads "Game news, Rust, January update: better boats and quieter nights, 14:02", then the button.

## Choosing games

![The games with news, in the settings of the server](desktop-game-news-settings.png)

![Choosing a game and a channel](desktop-game-news-add.png)

- **The games that Steam installed on this computer** are offered. The app finds them on the disk, and the list leaves the
  computer only for the one that is chosen. With more than eight, there is a box to search in them.
- **Any other game** goes by the address of its page on Steam. The app takes the number and the name out of the address. The
  name can be changed.
- **"Only updates"** is chosen at first. The window says that some makers never mark theirs, because an empty channel
  would look like a fault.
- **Only text channels** that the person can see are offered.
- **Nothing old is posted.** The first post comes with the next update.

![No games, off, turned off again, the menu, no answer, taken off, wrong and right addresses, no Steam, twice, too many, not saved, a game that some can't see, and the host's part once it is on](desktop-game-news-settings-states.png)

- **If Steam's last answer was no use,** the line of the game says so. The app can't know whether Steam is down or the
  number is wrong, so it names both.
- **If a game on the shelf is closed to some** who read the channel, the window says how many before it is saved. They would read
  its name in the posts.
- **"Take it off"** asks nothing and has "Undo" for 10 seconds. What was posted stays.
- **"Undo" adds the game again,** so an update from those seconds is left out.

## The host's part

![For the host, on the page "Health", before it is on](desktop-game-news-host.png)

- **It is off at first, and the switch is on the machine,** in `settings.env`. The app shows its state and the line to
  copy, and has no switch of its own. So nobody with only a password for the app can make the server contact someone.
- **The card says whom the server contacts** and what they see, before the line that turns it on.
- **It counts for the whole machine,** so it is the same on the page of every server there.
- **Someone who doesn't host** has no page "Health", and learns nothing of it.

## On Android

![News in a channel, the games during a call, choosing a game, and the host's part](android-game-news.png)

- **There is no list of installed games,** because a phone has none from Steam. The address can be pasted. If the clipboard has
  one, the phone offers it above the keyboard. The app doesn't look by itself.
- **During a call,** mute, deafen, leave and "Encrypted" stay below each of these pages.

## What it needs

| From | What |
| --- | --- |
| The server | Whether the host has it on, and the games in channels that this person can see, with their channel, what is posted, and whether Steam's last answer worked |
| | Whether this person may change them |
| | A post with the game, the title and the address |
| | From the shelf, once both are there: how many people who read the channel can't see the game |
| The device | The installed Steam games, with their numbers |

## In the other interfaces

A post shows where an interface shows what the server writes, with the same button. The settings open in the normal view.

## Beyond the plan

These points came up while drawing. They are proposals by `ux-engineer`, and the owner has not seen them.

1. **It is called "Game news",** and not "Patch day".
2. **The list of all games is a page in the settings.** The map had the choice only at the game on the shelf. But the
   shelf comes later, and a game with news doesn't have to be on it.
3. **The host's switch stays on the machine,** as with the host's own AI. The app only explains it.
4. **The app offers the Steam games on this computer,** so that nobody has to look for a number.
5. **The window warns** if people who read the channel can't see the game on the shelf.
