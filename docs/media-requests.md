# Asking for films and series

How people can ask for a film or a series to be added to the group's Plex server, without
leaving Null9. [Seerr](https://docs.seerr.dev/) already handles such requests: it knows what the
Plex server has, who may ask for what, and hands approved requests on. Null9 becomes another way
to use it. **Test versions have it behind the switch for 0.5.0, and searching and asking were not
tried with a real Seerr yet** ([#542](https://github.com/Sinoffate/null9/issues/542)). It shares
its Plex sign-in with watching videos together ([#529](https://github.com/Sinoffate/null9/issues/529)).

## What people get

- **A page "Requests on Plex"** in servers whose host has connected Seerr. Other servers don't show it.
- **Search** for a film or a series. Each result says whether it is on the Plex server already,
  asked for, on its way, or can be asked for.
- **"Request"** asks for a film, or for the seasons that the person picks. The app says at once
  whether it was approved or waits for someone.
- **"My requests"** lists what the person asked for and how far it is. They can take back one that
  nobody has decided on yet.

People sign in with their Plex account, once on each device.

## Who may do what

| To | Needs |
| --- | --- |
| Connect Seerr, or change its address | To be able to change the Null9 server's settings |
| See the page | To be a member |
| Search and ask | A Plex account that Seerr lets in |

Null9 adds no permission of its own. Seerr decides who may ask, how much, and whether someone
has to approve it. Null9 shows its answer in plain words, such as "You have asked for as many
films as you can this week."

Seerr lets in people who have access to its Plex server. Someone who is new there also needs its
setting "Enable New Plex Sign-In", or has to be added in Seerr first.

## The app talks to Seerr itself

The host enters Seerr's address in the Null9 server's settings. The Null9 server only keeps that
address and gives it to members. It never contacts Seerr, also not on the same machine.

1. The app asks about this Seerr by its address, as described [below](#the-plex-sign-in). Before
   the yes, it contacts neither Seerr nor Plex for this.
2. The person signs in to Plex in their browser, as for watching together. An earlier sign-in is
   used again.
3. The app asks Seerr whether it works with Plex. Then it sends the Plex token to Seerr, which checks
   it with Plex and starts a session.
4. Everything after that uses the session. It lasts 30 days, and the app then does step 3 again.

So Seerr needs an address with HTTPS that members can reach, like the Null9 server. The project
owner chose this way on 30 December 2026.

### Other ways we looked at

| Way | Why not |
| --- | --- |
| **The Null9 server passes everything on to Seerr.** Seerr could then stay closed to the outside | Everyone's Plex sign-in would go through the Null9 server. Whoever broke into it could collect them |
| **The Null9 server uses Seerr's API key.** Nobody would sign in to Plex | That key makes its holder an administrator of Seerr. The Null9 server would also have to be told which member is which Seerr user, and a mistake there lets someone ask as another person |
| **The app opens Seerr's own page** in a web view | Linux has no web view that every system shares. A link to the browser stays as the way out when something fails |

**Seerr's API key is never asked for,** by the app or by the Null9 server.

## The Plex sign-in

This is the part that needs the most care. [Decision 0019](decisions/0019-plex-sign-in-for-seerr.md)
holds the conditions.

- **Seerr keeps the Plex token of everyone who signs in,** also on its own page. It uses it later
  too, for example to read their Plex watchlist. A Plex token opens the whole Plex account, so
  whoever runs that Seerr could misuse it.
- **A host could enter an address that only looks like Seerr,** to collect tokens. The app can't
  tell the two apart. So the token never goes to an address before the person agrees, and the
  question shows that address and says what is at stake: "Whoever runs requests.example.com will
  receive a token that can open your entire Plex account: your libraries, your watch history and
  your devices. Only continue if you trust them."
- **The answer counts for exactly that address,** on that device, for that Null9 server. If the
  host changes the address, the app forgets the session and asks the same question again, also if
  the first address comes back later.
- **The password stays with Plex.** People type it only on Plex's own page in their browser.
- **A limited account is safer.** The question links to a page of the guide that suggests a
  separate, free Plex account that has only the group's library shared with it. A managed user of
  Plex Home would be limited too, but has no email address, which Seerr seems to need. The trial
  shows whether it works.
- The token and the session stay in the system's key store. They are in no log, and the Null9
  server never gets them.
- **Signing out** ends the session at Seerr and removes it from the device. Seerr still has the
  token. The app says so, and links to the page at Plex where a person removes a device.
- **Seerr keeps one token for each person, and the newest replaces the one before.** For the account
  that set Seerr up, Seerr uses it for its own work with Plex. If that person removes Null9 from
  their devices at Plex, Seerr can lose Plex until they sign in on Seerr's own page again. The app
  says this beside that link.

Watching together never sends this token to a Plex server of someone else. Such a server gets one
that is only for it.
Seerr is the one exception, and only after this question.

If Plex gives no such token for someone else's server, or the account's own, the app leaves that
server out. Its owner could otherwise take over the account. The person's own server may get the
account's token, because its owner has that already.

## Rules for the connection

- Everything in a search is encoded except letters, digits and `-._~`. Seerr refuses a bracket or
  a colon that is not.
- Only `https://` addresses, without a name or password in them. The Null9 server and the app
  both check that. The app follows no redirect to another address, so a token or a session can't
  leave that way.
- A path is refused at first. Seerr has no built-in support for one.
- The app sends the session only to that address, and sends Seerr nothing about Null9: no name,
  no server, no message.
- **What Seerr answers can be anything.** The app limits its size and the time it waits, shows
  text as plain text, and builds every address itself from numbers and checked names.
- Posters come through Seerr, so the app contacts nobody else for them. They go through the same
  checks as pictures from other people.
- If Seerr has its protection against forged requests turned on, the app sends back the value that
  Seerr gave it, as Seerr's own page does.

## What this shows to others

- **The Null9 server** learns only that it has a Seerr, and nothing about what anyone searches or
  asks for.
- **Seerr and its owner** see the person's Plex account, internet address, searches and requests, as
  on Seerr's own page.
- **Other members** see nothing. Those whom Seerr allows to see all requests see them there.

[Streamer mode](security-model.md#streamer-mode) hides Seerr's address, as it hides the Null9
server's. Nobody can say yes to an address while it is hidden.

## Not in the first version

- Approving other people's requests, and asking for 4K or for the specials of a series. Seerr's own
  page has all of that.
- A way to it in the command line interface, which people switch to the normal view for.
- A notification when something is ready. The page shows it, and Seerr can send its own.
- Going from a film that is ready straight to watching it together. That fits once
  [#529](https://github.com/Sinoffate/null9/issues/529) is built.
- Seerr with Jellyfin or Emby. The app says that it needs one with Plex.

## Not decided yet

- **Whether Plex's sign-in page and terms allow this.** Watching together has to answer that too.
- **Which versions of Seerr work.** On 30 December 2026, a trial with version 3.5.2 showed that the
  sign-in works as described here: people sign in on Plex's page, and Seerr takes the token alone.
  Searching and asking were not tried with a real Seerr yet, and neither was a managed user. What
  this page says about them comes from Seerr's documentation and descriptions of its code.

## In which order it is built

Each part is its own pull request. What people can notice stays behind the switch for
[0.5.0](plans/step-5-social.md#keeping-it-out-of-040).

1. This design, agreed with `security-engineer`.
2. A trial: sign in on Plex's page, sign in to a real Seerr with only the token, search, ask, and
   take it back. Also with a managed user of Plex Home.
3. The address in the Null9 server's settings, with its tests. The self-hosting guide tells hosts
   to enter only a Seerr that they or someone they trust controls, and members about a limited
   account.
4. The Plex sign-in in the app, shared with [#529](https://github.com/Sinoffate/null9/issues/529).
   Whichever is ready first builds it.
5. The question, the page and the setting in the app.

## How it is tested

1. A member searches for a film, asks for it and sees it under "My requests". It shows up in Seerr
   under their own name.
2. Someone without access to the Plex server, someone over their limit, and someone who asks for what is
   there already each read why it doesn't work.
3. Nothing is sent to Seerr before the person agreed to its address. A changed address asks the
   same full question again.
4. An address without HTTPS, with a password or with a path is refused, by the server and by the app.
5. A Seerr that redirects elsewhere gets no token or session sent there.
6. A Seerr that answers with something huge, broken or endless does no harm to the app.
7. The token and the session are in no log, no file and no request to the Null9 server.
8. Someone who may not change the server's settings can't change the address.
9. A server without Seerr, and an older server, show no "Requests on Plex" page.
