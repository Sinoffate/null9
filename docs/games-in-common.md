# Finding a game to play together

How a group can see which games all of them have. Each person collects their games from the
stores they use, and Null9 compares the lists. **This is a proposal for
[#539](https://github.com/Sinoffate/null9/issues/539). Nothing of it is built.**

## What people get

- **"Find a game"** in a voice channel, for the people in the call, or for people someone picks
  from the server.
- **Games that all of them have** come first, then those that only one of them lacks, with that
  person's name. People who don't share their games are named as "not sharing", and don't count
  as lacking a game.
- **"My games"** in the settings, with every game, where it came from, and what others see.

## Where the games come from

| From | What it gives | What it needs |
| --- | --- | --- |
| This computer | Games that Steam and the Epic launcher installed. The app finds these today for [which game someone plays](security-model.md#which-game-someone-plays) | Nothing. No account, and no outside company |
| Steam | Every game on the account, installed or not | A key that the host adds once, and "Sign in through Steam" by each person |
| By hand | Any game, such as one on a console | Typing its name |

Everything but Steam works on a server whose host adds no key.

## What each store allows

Checked on 30 December 2026.

| Store | Can Null9 read what someone owns? |
| --- | --- |
| Steam | **Yes.** Steam documents [the list of owned games](https://partner.steamgames.com/doc/webapi/IPlayerService) and [signing in on other sites](https://partner.steamgames.com/doc/features/auth) |
| Epic Games | **No.** Epic [shares](https://www.epicgames.com/help/c-34254770/c-33726977/a16686016?lang=en-US) the name, linked accounts, online status and friends, but not the games. Installed ones can be read on the computer |
| GOG | **No official way found.** Its [published interface](https://github.com/gogcom/galaxy-integrations-python-api) brings other stores into GOG's app, not the reverse |
| Xbox | **No official way found** for an app that is not an Xbox game. Microsoft's [rules](https://learn.microsoft.com/en-us/gaming/gdk/_content/gc/policies/pc/live-policies-pc) are written for games |
| PlayStation | **No.** We found only unofficial ways, and Sony's [terms](https://playstation.com/Terms) forbid scripts and other automated methods |
| Battle.net, EA, Ubisoft, Nintendo | **No official way found.** This was a shorter look than for the others |

Other programs do read some of these, with the store's private interface or its app's own
identity. We don't: it can break the store's terms and put someone's account at risk, it means
holding a sign-in that can do far more than read a list, and it stops working without notice.

**Steam's own files on the computer** also describe games that are not installed. We leave them
alone. They are not documented, and [a change in December 2026](https://insider.razer.com/razer-cortex-39/cortex-11-12-0-14-no-longer-detects-installed-steam-games-appinfo-vdf-removed-by-steam-93999)
broke other programs that read them.

## Connecting Steam

1. The host makes [a key](https://partner.steamgames.com/doc/webapi_overview/auth) with their own
   Steam account, and puts it in the server's settings file. Steam also asks for a domain name.
2. Someone presses "Connect Steam". Their browser opens Steam's own page, and they sign in there.
   Null9 never sees the password.
3. Steam sends them back to the Null9 server, which checks the answer with Steam and learns the
   number of their Steam account.
4. The server asks Steam for that account's games, and the app shows them.

- **"Game details" must be public** in the person's Steam privacy settings, because the server
  asks with the host's key. If the list comes back empty, the app says how to change that.
- **The key stays on the server.** Steam's [terms](https://steamcommunity.com/dev/apiterms) forbid
  giving it to anyone, so no app gets it, and it is never logged.
- **The list is read when the person asks for it:** on connecting, on "Sync now", and once a day
  if they turn that on. Steam's terms allow no other reading, and at most 100,000 requests a day.
- **The sign-in belongs to one account.** It carries a random value that works once, for a few
  minutes, and only for the account that started it. So nobody can attach their Steam account to
  someone else.
- "Disconnect" deletes the Steam number and the games that came from it.

Each person could use a key of their own instead, and then the Null9 server would never learn
their Steam account. But everyone would have to make a key and guard it, so few would.

## Sharing is each person's choice

- **It starts turned off.** Collecting games shows them to nobody.
- **Turning it on shows the list first.** The person can take games out, and nothing is shared
  until they press "Share these games".
- **A game that appears later waits** until the person picks it, as with
  [which game someone plays](security-model.md#which-game-someone-plays). The app says how many wait.
- **Only people who share a server with them** can compare, and only if they share their own games.
- **Comparing shows only games that at least two of the picked people have.** There is no page
  with someone's whole list. Someone who claims to have every game could still find out most of
  another person's shared list, so the app doesn't promise that it is hidden.
- Which stores someone uses, their Steam account and their time played are never shown.

## What the server keeps

| What | Until |
| --- | --- |
| The games that someone shares: the name, and Steam's number for it | They take the game out, stop sharing, or delete their account |
| The number of their Steam account | They disconnect Steam, or delete their account |

- It is stored, unlike the game someone plays now, so that a phone can use it and a group can plan
  while some of them are away. The host can read it. Backups keep it for as long as they exist.
- Games that are not shared stay on the person's device. The server passes on what Steam says, and
  forgets it.
- A list has at most 5,000 games. Names follow the same rules as a display name.
- None of it is logged.

## Telling games apart

- Two entries are the same game if Steam's number is the same, or else the name without
  capitals, spaces, punctuation and signs such as ™. A wrong match is possible, for example
  between an old game and its remake with the same name.
- **Null9 does not know whether people can play together across stores.** So the app says "check
  that it works between Steam and Epic" rather than promise it.
- **Which games are for several people** is in Steam's store. One of its addresses gave it without a
  key when we tried on 30 December 2026, but Steam does not document that address. The server would ask it only for the numbers
  of games, never for whom, and keep the answers. If it stops working, games are shown without
  that sign.
- How many people fit in a game is not in what Steam gives. Null9 does not guess it.

## Questions for `security-engineer`

1. May the server hold the Steam key and contact Steam, if the host turned that on?
2. Is it right to store shared lists in the database, or should they be kept in memory only, and
   be gone while someone is away?
3. Is the way back from Steam's page to the server safe as described above?
4. Is asking Steam's undocumented address about games acceptable?
5. Is it enough to say that comparing can reveal most of a shared list?

## Order of work

1. Lists, sharing and comparing on the server, and the screens, with installed games and games
   added by hand. This is useful alone, and contacts no outside company.
2. Connecting Steam.
3. The sign for games that several people can play.

## Out of scope

Starting or installing games, prices, achievements, time played, suggestions of games to buy, and
votes on what to play. [Polls](https://github.com/Sinoffate/null9/issues/477) cover the last one.
