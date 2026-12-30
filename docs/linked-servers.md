# Linked servers

How two groups with a Null9 server each can share one channel, without second accounts and without the servers talking to each
other. This is the security design for "Link two servers" in the [plan for chat and hosting](https://github.com/Sinoffate/null9/pull/560).
**Nothing of it is built.** It needs [guests](guests.md) and [several addresses at once](https://github.com/Sinoffate/null9/issues/93) first.
[Decision 0023](decisions/0023-linked-servers-with-signed-statements.md) has the choice behind it.

| Word | Meaning |
| --- | --- |
| **Host server** | The one where the shared channel lives |
| **Home server** | The one where the visitor has an account |
| **Visitor** | A member of the home server who uses the shared channel |
| **Statement** | A short text signed by the home server: this person is a member here |

## The idea

The channel stays on the host server, with its messages, its calls and its moderators. A visitor's app connects to that server itself. To get in, it brings a
statement from its home server. The host server checks the signature and gives the visitor a sign-in for that channel alone.

```text
   home server  -- 1. statement -->  visitor's app  -- 2. statement -->  host server
                                                    <-- 3. sign-in ----
```

- **The servers never connect to each other.** So neither has to be reachable for the other, and neither can be made to send requests somewhere.
- **A visitor is a kind of guest.** They use the tables, the tokens and the closed door of [guests](guests.md#the-idea), with a longer list of what is open.
- **Calls stay as they are.** One media server, one encryption group.

## Making a link

Both owners take part, once:

1. The owner of the host server picks a channel and what visitors may do there. The app shows a **link code**. It holds the address, the host server's public key and a secret that works once, within
   an hour.
2. The owner of the home server pastes it, sees which address and group it is for, and picks who may visit: everyone, or one role. Their app fetches the home server's public key and
   takes it to the host server, with the secret.
3. The owner of the host server sees the name, the address and the key of the other group as a code of six groups of five digits, and says yes. The other owner sees the same code. The app asks them to compare it outside Null9, such as on the phone, because the name and address are only what the other side says of itself. **Until that yes, nobody can visit.**
   So a link code that fell into wrong hands connects nobody unseen.

- Making a link takes the **owner** of each group, with their password and their second step if they have one. Administrators can't, because it lets in people whom the group doesn't choose one by one.
- A host can turn links off for the whole machine, as with guests.
- **Everyone who can see the channel is told,** with a line in it and a lasting sign next to its name: "Shared with Foxes. Their members can read this from now on."
- Visitors see only messages from after the link was made. What was written before was written for others.
- One channel is linked with one other server. A visitor can't bring in anyone, and a channel can't be passed on to a third server.

## The statement

Signed with Ed25519 as a JSON Web Token, by the library that both servers use already for the tokens of calls. We write no format of our own.

| Field | Holds | Why |
| --- | --- | --- |
| `typ` | `null9-visit+jwt` | It can never pass for another token |
| `iss`, `aud` | The link's id with the key of the home server, and with that of the host server | It is good for this link at this server, and nowhere else |
| `sub` | A random id of this member **for this link** | The host server recognizes someone who comes back. Two host servers can't tell from it that they have the same visitor. The name, a picture and the internet address can still show it |
| `name` | Display name | Shown with the name of the home server |
| `iat`, `exp`, `jti` | Five minutes, and a random id | Used once, right away |
| `ended` | The `sub` of those who may no longer visit, and since when | [See below](#when-someone-may-no-longer-visit) |

The host server:

- takes the key from the link, never from the token, and accepts EdDSA only. It allows the clocks to differ by two minutes.
- refuses a `jti` that it saw before, and anything over 16 KB.
- treats every text in it as untrusted, and cleans the name like any display name.

**The signing key** is a new secret of each machine, `secrets/link-key`, made by `setup.sh`. It is not the key for calls, because a host can replace that one without harm. Losing this
one ends all links. It goes into the guide's list of what to back up.

**If it is stolen, a new key isn't enough.** The host servers trust the old one until their owner ends the link. So the command that replaces it lists all links, and says that each of those owners has to end theirs and make a new one. Until then the thief can
send visitors as if they were this group.

**The home server learns** who asked for a statement for which link, and when. **It doesn't learn** what they do there.

## The visitor's sign-in

- It lasts until 24 hours after the statement. The app gets a new statement when half of that is over, while it runs.
- The app asks before the first visit. It says that the other server sees the visitor's name, what they write there and their internet address, who runs it, and its youngest age. A picture goes along only if the person
  says so.
- **The address comes from the home server.** A dishonest one could name another. So the app shows it, and asks again if it ever changes.
- The app keeps this sign-in like that of a separate server. It has its own device key, because
  [no key is used on two servers](call-keys.md#how-long-a-device-key-lives). So someone you verified at home has to be verified once more here, and the app says why.

What the owner of the host server can allow, and nothing beyond it:

| Can be allowed | Never |
| --- | --- |
| Reading and writing in the channel, files, reactions | Seeing other channels, or a list of members |
| Joining its call, speaking, camera, sharing the screen | Invites, guest passes, further links |
| Writing threads and answering polls there | Private messages, friends, pokes, whispers, recording |
| | Any permission over others, the channel or the server, and mentioning everyone |

- The server cuts what a link allows down to the left side each time it checks, whatever is stored. Roles can't be given to visitors.
- **Names:** always "Tess · Foxes". Visitors can't take the name of a member, as with guests. They see the names of people who write or are in the call there.
- **Limits:** 100 visitors in a link, 5 links in a server. A home server could make up as many members as it likes, so the host's owner also sees how many there are and who is new.

## When someone may no longer visit

| Who ends it | What happens |
| --- | --- |
| The host server's moderators shut out a visitor | At once. The `sub` is refused from then on |
| The host server's owner ends the link | At once, for all visitors |
| The home server removes someone, or takes their role for visiting | No new statement. They are out after 24 hours at the latest, and mostly much sooner, as below |
| The home server's owner ends the link | The same. The app stops visiting at once, but only the host server's owner can throw out a changed app at once. So the app tells them to ask |

**The home server passes on who is out through the other visitors.** When someone may no longer visit, it asks the apps of the others that are online to renew. Each new statement has the `ended` list of the last 30 days, at most 200.
The host server ends those sign-ins right away. **It also remembers the time next to each `sub`,** the latest that it has seen, and refuses statements for that `sub` made at or before it. Otherwise someone could
keep an unused statement and come back for another 24 hours. A statement made later counts again, for someone who may visit once more. One online visitor with an honest app is enough. Without one, the 24 hours count.

The app says the 24 hours to the owners when they make the link. For a call that must be safe from someone at once, a moderator of the host server takes them out.

## What is kept, and deleting it

- **On the host server:** the visitor's name, picture if any, `sub`, link, when they came last, and what they wrote. As for a member, moderators can delete messages, and the log keeps its 90 days.
- **"Stop visiting and delete what I wrote"** in the app does both on the host server, at once.
- **Deleting the account at home** can't reach the host server from there. So the app that deletes the account does the step above first, and says if a server did not answer. In any case the `sub` goes on the `ended` list
  with a mark that the account is gone, and the host server deletes everything of that visitor.
- **As a last way,** the host server deletes a visitor who had no valid statement for 90 days, with their messages. It says so in the channel's sign.
- **When a link ends,** visitors lose access. Until the day after, their apps offer to delete what they wrote. The rest stays for 90 days, as in the point above, and the sign in the channel says until when. The owner can delete it sooner.

These go into the table in [children's privacy](childrens-privacy.md) when it is built.

## What this does not stop

- **A dishonest home server** can send whoever it likes under any name of its own, and as any of its members. "Tess · Foxes" means "Foxes says that this is Tess". In calls, comparing codes shows who it is.
- **A dishonest host server** can read what is written in the channel and keep it, as for its own members. It can't hear the calls.
- **24 hours,** if no other visitor's app is online to carry the news.
- **Someone who left and comes back at home** with a new account gets a new `sub`, so a visitor who was shut out could return that way. If a home server lets that happen, the answer is to end the link.
- **Copies.** Members of both groups can copy what they see.

## How it is tested

1. All tests of [guests](guests.md#how-it-is-tested) for addresses and live updates, with a visitor's token and the longer list.
2. Statements that are refused: signed by another key, for another link, for another server, too old, used twice, with another algorithm or none, with a key in the header, too long.
3. A call token, a statement and a guest token are each refused where another of them belongs.
4. A link code used twice, after an hour, or without the last yes connects nobody.
5. Someone is removed at home while another visitor is online: out of the call and the channel within a minute, with new keys. With nobody online: after 24 hours at the latest. Someone who hands in a statement after they were on the `ended` list, but made before, is refused. An old list that arrives late doesn't throw out someone who was let back in.
6. A visitor finds no message from before the link, also not through search, replies, pins, threads and files.
7. A changed home server that sends a name of a member, 1,000 people, or an `ended` list with others' ids gets nothing beyond its own link.
8. The same person visits two host servers. Nothing that both have in common names them, apart from what they typed.
9. An account is deleted at home, and nothing of it is left on the host server after the next visit of someone else.
