# Guests

How someone without an account can join one call for one evening, and reach nothing else. This is the
security design for "Guest pass" in the [plan for chat and hosting](plans/chat-and-hosting.md).
**It is built,** and the app shows it from the release after 0.5.0 on. The [server interface](server-api.md#guests) has the addresses and messages. [Decision 0021](decisions/0021-guests-without-an-account.md) has the choice behind it,
and [linked servers](linked-servers.md) builds on it. Read [call keys](call-keys.md) first.

## What people get

- A member makes a **guest pass** for one voice channel. It ends at a set time, at most 24 hours later.
- A friend opens the link in Null9, types a name, and is in the call. No account and no password.
- Everyone sees "Guest of Ann" next to that name for as long as the guest is there.
- When the pass ends, the guest is out, the keys change, and the server forgets them.

## The idea

**A guest is not a member with fewer rights.** Around 150 places in the server take a signed-in person today, and new ones
come with each feature. If a guest were an account with a mark, each of them would have to remember to say no, and
one that forgets would let strangers in.

So guests are something else from the start:

- They stand in tables of their own, never in `users`, `members` or `sessions`.
- Their token is of another kind. The check that finds a signed-in person (`Caller`) does not know it, so every address
  answers `401` unless someone opened it for guests on purpose.
- [A short list](#what-a-guest-can-reach) says which addresses are open. A test goes through every address of the server with a guest's
  token, and fails if one that is not on the list answers anything but `401`.

## The pass

- **Who may make one:** a new permission, `invite_guests`. Administrators have it, and nobody else at first. The person also needs `connect` in that channel.
- **The code** has 128 random bits, like an invite. It stands behind `#` in the link, which browsers and web servers never log.
  A guest code is no good for making an account, and an invite is no good as a guest pass.
- **The server keeps only a hash of the code.** So the link is shown once, when the pass is made, and nobody can look it up later.
- **Uses:** once, unless the maker picks more, up to 10. All of them end at the same time.
- **What it allows:** hearing the call and watching shares and cameras, and speaking if the maker leaves that on. It never allows more.
- **Limits:** 10 guests in a call, 50 open passes for a server, and the limit for new accounts from one address.
  Wrong codes count towards it, and get the same answer as one that has ended.
- **A host can turn guests off** for the whole machine with `NULL9_GUESTS=off`. That also ends the passes that are open.

**A pass is never worth more than its maker.** The server looks once a second, together with everyone else in a call. When the maker leaves, is
kicked or banned, or loses `invite_guests` or `connect` there, their passes end, and so do the calls of their guests. A timeout ends them too. **A guest may speak only while the maker may:** if the maker is muted by a moderator or loses
`speak`, their guests fall silent as well. Otherwise someone who was muted could talk on as their own guest.

## Joining

1. The app shows the address from the link and asks before it contacts it.
2. The server tells the name of the group and the channel, who made the pass, when it ends, who runs the server, the youngest
   age, and whether someone records the call now, without a name. The app shows all of it, says that people in the call can record it, and asks for a name. It never asks for an age.
3. The app makes a device key for this pass alone, and joins the group of the call like anyone else.
4. Everyone in the call hears and sees that a guest came, and whose guest it is.

**Names.** The server refuses a name that looks like the display name or username of a member, by the rules
that the app uses for [verified people](call-keys.md#what-the-app-shows). That tells a guest that such a name is in use there, which we accept. A member can later take the name of a guest,
and the mark still tells them apart. The app draws the mark itself, outside the name, so nobody can type one.

**A guest is never alone.** They get in only while a member is in the call. When the last member leaves, the guests have 60 seconds before they are taken
out. Otherwise a link that got around would give strangers free calls on someone's machine. The same goes when the call is
[split into teams](server-api.md#teams): a guest stays in the channel of their pass, and never comes along to a team's.

## What a guest can reach

| Open to a guest | What they get |
| --- | --- |
| Looking at a pass, and using it | What step 2 above lists |
| The call of that channel | A token for the media server with the rights of the pass |
| A share in that channel | The [watch group](watch-keys.md) of that share, as anyone in the call |
| A [terminal](shared-terminal.md) in that channel | The same, and a connection that only brings its sealed messages. Anything that the guest sends there ends it |
| A live connection of their own kind | The messages for keys, the people in this call, their mute signs, who is talking, that [someone records](call-keys.md#the-sign), and when the pass ends |
| Saying that the recording sign was shown | As for everyone. A guest gets the sign before any keys, and arrives muted |
| The pictures of people in this call | Only while both are in it |
| Leaving | The pass is used up |

**Everything else is closed:** other channels and their names, the list of members, profiles, messages, files, search, statuses, games,
friends, private messages, pokes, whispers in either direction, the soundboard, join sounds, starting a recording, themes, emoji, [reactions to a stream](streams.md#reactions), reports and settings.
[Ready checks, wheels, small games, pick and ban, and games with secret roles](server-api.md#rounds) go on without guests: they are not asked or told. The same is true of [predictions](server-api.md#predictions), the [timer](server-api.md#timer) and the [waiting list](server-api.md#waiting-list-for-a-full-team).

- **The live connection is a separate one.** It sends only the kinds in the table, picked by name. It is not the members' connection
  with parts taken out, because a new kind of message would then reach guests until someone notices.
- **People in the call** come with a user id, a display name and a picture. Not the username, the roles or the status.
- **No writing in the first version.** The plan lets guests write in the chat of the call. A voice channel has none today: only
  a [stream](streams.md) has a chat, and older messages stand in it. If calls get a chat, guests may see what was written while they were there.

## In the encryption group

Most of [call keys](call-keys.md) applies unchanged. A guest's name in the group is `<guest id>:<session id>`, both random.

- **A guest is on the member list,** like everyone who can decrypt the call. So a server can't bring in someone as a guest without a row for them.
- **Members commit first.** A guest makes a commit only if no member who is there does. The app checks every commit in the same way, whoever made
  it, so this is about calm and not about trust: a guest with a broken app holds up nobody. If a new group has to start, the server picks a member to make it.
- **A guest can't be verified.** Their key is gone after the evening, so the app doesn't offer to remember it. The
  call code and the person code work, and are how a member makes sure who the guest is.
- **When a pass ends,** for whatever reason, the server does what it does [for a removal by a moderator](call-keys.md#when-someone-is-removed-by-a-moderator): it writes the end down first, cuts the media
  connection, gives out no more tokens, and has the group change its keys.
- **The end is checked, not only planned.** Each check of a guest's token compares the time. So a pass has ended even if the clean-up is late or
  the server was off.
- **While the Null9 server is down,** nobody ends a media connection that is already open, as for [members](call-keys.md#what-this-does-not-stop). It ends when the server is back.

## Keeping order

- Muting a guest and taking them out work as for a member, with the same permissions.
- **Taking a guest out ends the pass** and all uses left on it. Otherwise the same person would be back with the same link. There is no ban, because there is no account to
  ban. A new pass is needed, and that is someone's decision.
- Anyone in the call can turn a guest down or mute them for themselves.
- The log says who made a pass, for which channel and how long, when it was used, and when and why it ended. As for deleted accounts, it doesn't hold the name that the guest typed.

## What is kept

| What | Where | Until |
| --- | --- | --- |
| The typed name, the pass and a hash of the token | Database | The pass ends. The server clears it within a minute |
| The guest's device key and token | Key store of the guest's device | The pass ends, also if the server can't be reached |
| Internet address | Log files of the server's parts | As for [everyone](childrens-privacy.md#the-main-things-a-server-holds-about-a-person) |
| That a pass was made and used | Log of the server | 90 days |

The app deletes the key and token by its own clock, so a clock that is wrong ends the call early or keeps them too long. The
server refuses them at the right time in any case. If the key store of the device won't delete them, the app says so and tries again at
the next start.

They are in the table in [children's privacy](childrens-privacy.md) too.

**Staying:** a guest who gets a normal invite makes a normal account, with a new id and a new key. Nothing ties it to the guest.

## Older apps

- An older app doesn't know guests and has no name for them. It says "Someone", and shows them in the call all the same. So nobody is hidden,
  but the mark is missing. The one who makes a pass is told if someone in the call has such an app.
- An older server doesn't know the link. The app says that this server can't take guests.

## What this does not stop

- **A dishonest server** can call a guest a member, or a member a guest. It hands out names and marks, as it does for everyone. It can't hide that someone is in the group.
- **Passing on the link.** Whoever has it first can use it. That is why one use is the default, and why the call sees each arrival.
- **Recording.** A guest can record with another program, like a member.
- **Coming back under another name,** if someone makes another pass.

## How it is tested

1. Every address of the server, taken from its own list, with a guest's token: only those in the table answer. The same for a guest code used as an invite, and an invite used as a guest code.
2. The live connection of a guest gets nothing about another channel, a message, a member outside the call or a new kind of event, while all of that happens.
3. A guest hears nothing from after the end of the pass, also with a changed app that keeps its old token, and also when the server restarts just then.
4. The pass ends when its maker is kicked, times out, or loses the permission. The guests are out within the time that a removed member is. When a moderator mutes the maker, the guests are silent too, also with a changed app.
5. The last member leaves, and the guests are out after 60 seconds.
6. A guest first in the order for commits doesn't slow down the next change of keys.
7. After the end, no table holds the typed name, and the log file holds neither code nor token.
8. A guest with the name of a member is refused, also with look-alike letters.
9. A guest who joins while someone records sees the sign and hears its sound before they get a key.

`app/integration_test/guest_test.dart` holds real calls between a member and a guest, with a real server, media server and sound.

## For whoever builds it

The permission is bit 56, and the database change is 0078. The security review looks first at the test that goes through all addresses, the
separate live connection, and the end of a pass during a call.
