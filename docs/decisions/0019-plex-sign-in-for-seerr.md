# 0019: Let a person's Plex sign-in go to the group's Seerr

**Status:** Proposed, 2026-12-30. The project owner chose that each app talks to Seerr itself,
and `security-engineer` accepts it under the conditions below. Nothing of it is built.

## Context

[Asking for films and series](../media-requests.md) goes through Seerr, which a host runs. Seerr
lets people in when it gets their Plex token, checks it with Plex, and keeps it.

The design for watching videos together ([#530](https://github.com/Sinoffate/null9/pull/530)) says
that a Plex token goes only to Plex and to servers that Plex lists for the account. Plex
doesn't list Seerr. The host of the Null9 server enters its address, and the app can't tell a
real Seerr from a page that collects tokens.

**A token opens the whole Plex account:** its libraries, what the person watched, and their
devices. That is what someone loses who trusts the wrong address.

## Decision

The app may send a person's Plex token to one Seerr address for each Null9 server. This is the
only exception to the rule above. The conditions:

1. **The question says what is at stake,** in these words or stronger ones: "Whoever runs this
   address will receive a token that can open your entire Plex account: your libraries, your watch
   history and your devices." It shows the full address.
2. **The yes counts for that exact address only.** Any change ends the session and asks again,
   with the same question, as loud as the first time. The app never just says that the address
   was updated.
3. **The Plex password never goes to Seerr or into Null9.** People sign in on Plex's own page in
   their browser. A trial confirms how a real Seerr takes the token before the app part is built.
4. **People are pointed to a limited Plex account,** and hosts to their duty: enter only the address
   of a Seerr that they or someone they trust controls. Both stand in the self-hosting guide, and
   the question links to the first.

The token never goes to or through the Null9 server, also not to make the setup easier.

## What follows

- Seerr must have an HTTPS address that members can reach.
- The code that sends the token to Seerr stays apart from the shared Plex sign-in. The shared
  part can reach only Plex and the servers that Plex lists.
- Someone can still say yes to a bad address. The question makes that less likely and can't rule
  it out.
- Signing out of Null9 does not take the token back from Seerr. The person does that at Plex.

## Other ways we looked at

- **Passing requests through the Null9 server** would put everyone's Plex sign-in within reach of
  whoever breaks into it.
- **Using Seerr's API key in the Null9 server** needs no Plex sign-in, but makes the server an
  administrator of Seerr.
- **Only linking to Seerr's page** is safest for Null9 and gives the same token to the same Seerr.
  The owner asked for requests inside the app.

## Correction, 2026-12-30

The context and "What follows" say that a Plex token goes to servers that Plex lists for the
account. That is too wide: the owner of a shared server could take over the account. A Plex server
of someone else gets only the token that Plex lists for that server, and never the account's.
[Watching videos together](../watch-together.md#plex) has the rule. Nothing else here changes.
