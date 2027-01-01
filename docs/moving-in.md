# Moving in from Discord or TeamSpeak

Null9 can copy the channels, groups, roles and permissions of a server on Discord or
TeamSpeak. It starts under "Add a server", or on the page "Server" in the settings of a server
that exists. Until 0.5.0 is out, the app only shows it with the switch "Try what comes after
0.5.0". The code is in `app/lib/move_in/`, and the server's part is in
[the interface](server-api.md#moving-in).

People, messages, files, bans and passwords are not copied.

## How it stays safe

- **The person's own app reads the old server.** The Null9 server never gets its address, key or
  password, only the names and permissions that come out of it.
- **A TeamSpeak key is kept nowhere.** It is not saved or logged, is in no error message, and is
  let go once everything is read.
- **No key goes over an unencrypted connection outside the home network.** The app looks up the
  address once, checks that all it finds are in the ranges for home networks, and connects to the
  one it checked.
- **Administrator rights are never copied.** The app says which roles had them, and a person gives
  them by hand.
- **Nothing opens that was closed.** What has no match stays off and is listed. Where everyone may
  do more on the new server than on the old one, the app closes each channel that moves in.
- **All or nothing.** The server makes everything in one step.

The preview shows every channel, group and role, and each can be unticked. On a server that
exists, what is there stays: a name that is taken gets a number behind it, and what everyone may
do only changes if the person ticks that.

The preview can also keep everything together in one group, named "Discord" or "TeamSpeak" unless the
person types another name. The old groups go inside it, as open or closed as they were. So a group can
bring its Discord and its TeamSpeak server into the same Null9 server and still tell them apart. Names
of channels and groups then stay as they were, and only roles get numbers. This is ticked on a server
that exists, and not for a new one. A server from before
[groups in groups](server-api.md#groups-in-groups) doesn't offer it.

## Discord

It takes the link of a server template, which a person makes in the settings of their Discord
server. A template has no people or messages in it. The app asks Discord for it without
signing in, so Discord sees the internet address of the device.

Tried on 2026-12-31 with two real templates, one of them with closed channels and several roles.
Both could be read without signing in, and the Null9 server made everything from them.

- Announcement channels and forums become text channels. On a stage, nobody can talk until a role
  is allowed to.
- Slow mode, limits on people, age marks and exceptions for single people are not copied. Each
  channel says so.

## TeamSpeak

It takes the address of the server and a key for its web query, with TeamSpeak 3 or 6. The host
turns the web query on with `query_protocols=http` for TeamSpeak 3, or
`TSSERVER_QUERY_HTTP_ENABLED=1` for the TeamSpeak 6 image. This command makes a key that runs
out after a day:

```text
apikeyadd scope=manage lifetime=1
```

A key with `scope=read` can't read groups. One with `scope=manage` can also change the server,
so delete it afterwards.

- **It goes slowly on purpose.** TeamSpeak stops answering for 10 minutes after about 10
  questions in 3 seconds. The app asks one a second, and needs one for each channel.
- The group that new people get becomes "everyone". The other server groups become roles, those
  with more power first. Channel groups are not copied.
- There, a group can take a permission away from people who have it from another group, and new
  people's permissions end once they get a group. Neither is so here. The app lists the first
  with the role.
- A channel with others below it becomes a group, with deeper ones in the same group. Spacers
  become spacers.
- Where a channel needs power to join, see, talk or upload, it is closed to everyone and open to
  the roles with enough power.
- Null9 has no channel passwords, so a channel that had one is closed until a role is let in.
