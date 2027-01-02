# Ready-made servers

"Add a server", then "Make a server", asks what a new server is for: gaming, a project, a family, or
nothing yet. Null9 shows all its channels and roles first, and each can be renamed or unticked. Until
0.5.0 is out, the app only shows it with the switch "Try what comes after 0.5.0".

The lists are in `app/lib/ready_made/patterns.dart`. The app sends them as what
[moves in](server-api.md#moving-in), so all of it is made or nothing.

| For | Roles, the highest first | New people get |
| --- | --- | --- |
| Gaming | Moderator, Member | Member |
| A project | Lead, Member, Visitor | Member |
| A family | Parent, Child | Child |
| Empty | None | None |

## Who can do what

- **Nobody becomes an administrator,** and no role can make or give roles, ban or remove people from the
  server, or delete channels. The owner can change that later.
- **Each role says what it can do and what not.** The sentences stand beside the permissions in the
  list, and a test fails if one changes without the other.
- **Someone without a role** can only read and write, and sees no closed channel. So an invite that
  gives no role opens no more than "Visitor" has.
- **Without any role at all,** everyone can do what they can on any new server. Otherwise nobody
  but the owner could talk. Closed channels stay closed.
- **A closed channel stays closed** if a role that it is open for is not made, and says who sees it.
- **Who makes channels can't close them.** "Lead" and "Parent" lack the permission to say who sees a
  channel, and the page says so. A channel that they make is open to everyone at first.

## What to know when changing it

- `server/tests/api/files/ready_made_from_app.json` is what the app sends. A test of the app checks
  the file, and one of the server makes each server from it and looks what people with each role see.
- The channels of "Empty" are those that the server makes by itself. Left as they are, the app asks
  for a plain server.
- `moves_in_ready_made` in the [account](server-api.md#accounts) says that the server knows
  `ready_made`. Without it, the app shows the old field for a name.
- "Away" is a voice channel like any other. Someone with the right to do so chooses it as the away
  channel in the settings of the server.
