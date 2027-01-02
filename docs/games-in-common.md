# Finding a game to play together

How a group can see which games all of them have. Each person collects their games from the
stores they use, and Null9 compares the lists ([#539](https://github.com/Sinoffate/null9/issues/539)).
**It is built.** Test versions of the app show it to people who turn on "Try what is coming in 0.5.0".

## What people get

- **"Games in common"** above the channels of a server. It starts with the people in one's own call,
  and anyone else on the server can be picked. "Find a game" in the menu of a voice channel opens it
  with the people in that call.
- **Games that all of them have** come first, then those that only one of them lacks, with that
  person's name. People who don't share their games are named as "not sharing", and don't count
  as lacking a game.
- **"For several people"** under a game, for people who connected Steam. Those games come first.
- **"My games"** on that page, and under "Games" in the settings, with every game, where it came
  from, and which ones are shared.

## Where the games come from

| From | What it gives | What it needs |
| --- | --- | --- |
| This computer | Games that Steam and the Epic launcher installed. The app finds these today for [which game someone plays](security-model.md#which-game-someone-plays) | Nothing. No account, and no outside company |
| Steam | Every game on the account, installed or not | A key that each person makes on Steam's site, and their Steam profile address |
| By hand | Any game, such as one on a console | Typing its name |

Everything but the Steam account works without a key, and the Null9 server never contacts a store.

## What each store allows

Checked on 30 December 2026.

| Store | Can Null9 read what someone owns? |
| --- | --- |
| Steam | **Yes.** Steam documents [the list of owned games](https://partner.steamgames.com/doc/webapi/IPlayerService), for anyone with a key |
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

The project owner chose on 30 December 2026 that everyone uses a key of their own.

1. "Connect Steam" explains the steps and opens [Steam's page for keys](https://steamcommunity.com/dev/apikey)
   in the browser. Steam [asks for](https://partner.steamgames.com/doc/webapi_overview/auth) an
   account and a domain name, and to agree to its terms.
2. The person pastes the key and the address of their Steam profile into the app.
3. The app asks Steam for that account's games and shows them on this device.

- **The key never leaves the device, except to Steam.** It stays in the system's key store, and is
  never logged or shown again. The Null9 server gets neither the key nor the Steam account.
- **The app says to guard the key like a password,** and that Null9 never asks for it anywhere
  else. "Disconnect" deletes it from the device, and links to Steam's page, where it can be
  cancelled for good.
- **The app sends it only to Steam's documented address,** over an encrypted connection, and
  follows no redirects. Steam sees the person's own internet address, as it does when they use
  Steam.
- **The list is read when the person asks for it:** on connecting, on "Sync now", and if they turn
  that on, when they open "My games", at most once a day. Steam's [terms](https://steamcommunity.com/dev/apiterms) allow no other
  reading.
- **Cancelling, disconnecting or signing out** while Steam is asked keeps nothing of its answer.
- **Signing out of Null9** deletes the key and the list from Steam on that device. The key belongs to
  the account that connected it, so someone else who signs in there can't use it.
- **The list from Steam** is kept in the app's settings on the device, which are not encrypted. The
  key never is.
- **Each device needs the key** to sync. What someone already shared shows on all their devices
  without it.
- If the list comes back empty, the app explains Steam's privacy setting "Game details". A trial
  has to show whether a person's own key also reads their list while that is private.

The other way was one key from the host, with "Sign in through Steam" for everyone else. It is
less work for each person, but the server would know everyone's Steam account and contact Steam.

## Sharing is each person's choice

- **It starts turned off.** Collecting games shows them to nobody.
- **The person sees the list first.** They can take games out, and nothing is shared until they press
  the button to share them.
- **A game that appears later waits** until the person picks it, as with
  [which game someone plays](security-model.md#which-game-someone-plays). The app says how many wait.
- **Only people who share a server with them** can compare, and only if they share their own games.
- **Comparing shows only games that at least two of the picked people have.** There is no page
  with someone's whole list. Someone who claims to have every game could still find out most of
  another person's shared list, so the app doesn't promise that it is hidden.
- The server never learns anyone's Steam account or time played. Null9 doesn't show which store a game
  is from, and the server leaves Steam's number out of its answer. It does compare by that number, so
  someone who sends made-up entries could find out who has a game on Steam.
- **Whoever shares games can always stop,** also with "Try what is coming in 0.5.0" turned off.

## What the server keeps

| What | Until |
| --- | --- |
| The games that someone shares: the name, and Steam's number for it | They take the game out, stop sharing, or delete their account |

- It is stored, unlike the game someone plays now, so that a phone can use it and a group can plan
  while some of them are away. The host can read it. Backups keep it for as long as they exist.
- Games that are not shared stay on the person's device, and so does everything else from Steam.
- A list has at most 5,000 games. Names follow the same rules as a display name.
- None of it is logged.

## Telling games apart

- Two entries from Steam are the same game if Steam's number is the same. An entry without a
  number, such as one from Epic, joins the game with the same name, without capitals, spaces,
  punctuation and signs such as ™. A wrong match is possible, for example between an old game and
  its remake with the same name. Nobody can make two games of others into one by sending wrong
  names or numbers.
- **Null9 does not know whether people can play together across stores.** So the app says "check
  that it works between Steam and Epic" rather than promise it.
- **Which games are for several people** is in Steam's store. One of its addresses gives it without a
  key, last tried on 2 January 2027, but Steam does not document that address.
  - The app asks when someone who connected Steam opens "Games in common", 100 games at a time.
  - It asks about all of their games on Steam that it doesn't know yet, and not only about those in
    common. Otherwise Steam could see what a group looks at.
  - It keeps the answers on the device for a month, or until they disconnect or sign out.
  - A game that only the others have on Steam has no sign, and neither has one from another store.
    So a game without the sign may still be for several people.
  - If the address stops working, games are shown without the sign.
- How many people fit in a game is not in what Steam gives. Null9 does not guess it.

## What `security-engineer` asks for

From [the review of this design](https://github.com/Sinoffate/null9/pull/541):

- The key goes to Steam in the header `x-webapi-key` and never in an address, because addresses end
  up in error messages and logs. A test makes a request fail and looks for the key in the message.
- Without a key store, the app asks for the key each time and never writes it to a file.
- Steam's undocumented address is asked only about games that came from Steam, and only after the
  person connected it. The answer is untrusted: it has a size limit, and gives nothing but the
  sign.
- Comparing is limited in how often. Someone who is blocked, or blocked the other, sees "not
  sharing".

## Order of work

1. Lists, sharing and comparing on the server, and the screens, with installed games and games
   added by hand. This is useful alone, and contacts no outside company.
2. Connecting Steam.
3. The sign for games that several people can play.

All three are built.

## Out of scope

Starting or installing games, prices, achievements, time played, suggestions of games to buy, and
votes on what to play. [Polls](https://github.com/Sinoffate/null9/issues/477) cover the last one.
