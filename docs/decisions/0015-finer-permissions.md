# 0015: Add TeamSpeak's level of control with named settings

**Status:** Accepted by the project owner, 2026-12-30. This adds to
[0004](0004-permissions-from-ranked-roles.md) and replaces nothing in it.

## Context

The project owner wants control as fine as TeamSpeak's. Its server 3.13.9 knows about 250
permissions. It has power numbers, limits, groups that count in one channel, ways to take
something away, and a separate setting for who may hand a permission out. Null9 has 22
permissions and one order of ranks. How permissions are stored and combined is hard to
change once servers rely on it.

## Options

| Option | Gains | Costs |
| --- | --- | --- |
| Named settings on top of ranked roles | The same kinds of control, in words, and today's roles keep working | The most design work |
| TeamSpeak's numbers | Familiar to people who run TeamSpeak | Replaces 0004, and its own users find it confusing |
| Only more permissions | Quickest | No limits, channel roles or protection |

## Decision

Named settings, in five parts.

### 1. Smaller permissions

22 become 45. The broad ones keep their name and lose these parts:

| Today | Becomes separate |
| --- | --- |
| `manage_channels` | Make channels, delete channels, arrange channels with groups and spacers, change the voice quality |
| `manage_roles` | Give and take roles, change the permissions of a channel, see why someone can do something |
| `manage_server` | Limits for sharing and viewers, the recording switch, the away channel, everyone's invites |
| `ban_members` | See the bans, undo bans |
| `move_members` | Take people out of a call, join a full channel |
| `mute_members` | Turn off someone's join sound |
| `share_screen` | Stream without joining the call, send the sound of a share |
| `manage_messages` | Remove reactions, remove themes |
| `attach_files` | Share themes |
| Allowed for everyone | Record calls, use a join sound |

The sound of a share still needs `speak` too, or it would be a way around a mute.

Ten parts can only be set for the whole server, because what they allow is not about one
channel: the four from `manage_server`, seeing and undoing bans, turning off
someone's join sound, removing and sharing themes, and using a join sound.

Giving roles can also be allowed for one channel or group since roles can be held there (part 4),
and counts there only for those. Whoever may not change the settings of a channel was denied it
there with the update. Until 2026-12-30 this record had it among those for the whole server.

Three rules stay stricter than the table, or people would gain something with the update.
Following a group still needs `manage_channels` as well as the part for channel permissions.
Listing invites still needs `create_invites`. A new channel with its own voice quality needs
the part for that too. The away channel's part is checked whenever that setting is sent, even
unchanged, because the answer could give a hidden channel away.

### 2. Limits

A role can set the longest timeout and ban its people may give, their largest file and
total file space, temporary channels at once, uses and lifetime of invites, and the size,
frame rate and speed of a screen share. Only roles that set a limit count, and the most
generous of them wins. The server's own limit still holds. Nobody can set a limit above
their own. Apps apply the one for screen shares, because the server can't look inside
encrypted video.

### 3. Always and never

A role says allow, not set, never or always for each permission. Never wins over
everything that allows, also over always. With always, no channel can deny it, and only
administrators can set it. Neither changes what the owner and administrators can do.

### 4. Roles in one channel or group

A person can hold any role in one place only. There is still one list of roles, so a
channel role has its place in the same order as the others. The steps are now:

1. everything the person's roles allow
2. the override for everyone
3. the overrides for the person's other roles, where an allow beats a deny
4. what a role held in this place allows
5. the override for the person

Then always and never, and last what can only take away: a timeout, a mute and a removal.
A role held in a place gives only what can be set for a channel. A channel that follows
its group also uses the roles held in that group.

### 5. Who can act on whom, and who can hand it out

- A role can say who may kick or ban, time out, mute, move or whisper to its people. This
  only makes the rank rule stricter.
- For each permission of a role, giving it to others is separate from having it.
- A role can name other roles that may give it. Their people need no `give_roles`. In one channel
  or group, they also need everything there that the role allows.
- A role that others may give can't give another one, and giving someone a role that may give
  others takes being able to give those too. Otherwise two people could do for each other what
  neither may do alone.

## What follows

- Nobody's access changes with an update. Whoever was allowed or denied a broad permission
  gets the same for all its parts, in roles and in overrides.
- An older app sends back every name it was given, also those it does not know. So a request
  says whether its app knows the parts. Without that, a broad name that changed changes all
  its parts, and one that stayed the same leaves the stored parts alone. The expected
  permissions it sends hold every name too, so a save from an old view answers `409`.
- An older app may show a broad name for someone who has only what is left of it. That shows
  too much, but gives nothing: the server refuses the rest, and saving something else
  changes no part.
- What a role allows stays one 64-bit number, which has room for 63. Never, always and
  "may not give to others" are each a number of their own. The last one holds what is kept back, so
  that it starts empty. Limits have their own columns.
  All are read together with the roles, for each check anew.
- A change to any of them tells every app that access changed, in the same transaction. The
  database check that guards this for `roles.permissions` covers the new columns too.
- The limits for screen shares are a rule that apps follow. They protect nothing by
  themselves, and nothing may rely on them.
- Each new setting comes with its answer in "why can they do this?", the preview, the trial
  run and the log.

## Security conditions

From the design review by `security-engineer`. The pull request for each part shows a test
for its conditions.

- **Rank in a place.** A person ranks there by the highest role they hold there or in the
  server, and so does whoever they act on. It counts only for actions in that place, and
  moving someone needs it in both channels. So a Channel Admin placed below the staff roles
  can never act on staff.
- **Giving a role without holding all it allows.** Only someone who could give the role
  themselves may name others. Those can only give a role below their own rank, and never to
  themselves. The role can't hold `administrator` or any permission to change or give
  roles. That is checked again whenever the role changes: the server refuses to add one
  while others are named.
- **Giving a permission.** Allowing it for a role takes the right to give it. That never
  lifts a role to the giver's own rank or above.
- **Always on `view_channel`** opens every private channel to the role: the channel, its text
  and who is there. It gives no `connect`, no `speak` and no call key. The "why" answer,
  the preview and the log show it plainly.
- **Protection adds up.** When someone has several roles, whoever acts has to be allowed by
  every one of them that says who may act, and still has to outrank the person.
- **The owner and administrators** can't lose anything to never or a deny, and who may act
  on a role doesn't bind them. An administrator still has to outrank the person. Only the
  owner is above every role.
- **Raising a limit by removing one.** Taking a limit away, deleting a role that has one, or
  taking such a role from someone can raise what a person may do. It takes the same as
  setting the higher limit.
- **Copying a channel's settings** is one trial run and one save for all of them, so that a
  private channel is never open in between.

## Sources

- TeamSpeak's `permissiondoc.txt` and default groups, in its
  [server image](https://hub.docker.com/_/teamspeak), version 3.13.9
- [TeamSpeak users on its permissions](https://community.teamspeak.com/t/why-are-permissions-so-unnecessary-confusing-how-does-the-system-work/63916)
- [Grant, skip and negate](https://community.teamspeak.com/t/grant-skip-negate/40863)
