# 0017: Connect two people directly for calls, messages and files

**Status:** Proposed, 2026-12-30.

## Context

Until now, everything private was to go through the Null9 server, sealed. The project owner decided on 2026-12-30 that private calls and
messages go directly between devices instead. The server holds a sealed message only while someone is away, and carries a
call only when the networks allow no direct connection.

## Options

For how calls go when there is no direct way:

| Option | Gains | Costs |
| --- | --- | --- |
| **The media server that is there** | Nothing new to run or to open in a firewall. The path is tested already | The app has to change from one kind of connection to another during a call |
| Let the TURN server forward traffic | One kind of connection for everything | Strangers could try to use the server to reach other machines. It is [turned off on purpose](../self-hosting.md#what-runs) |

For the order of messages:

| Option | Gains | Costs |
| --- | --- | --- |
| **A numbered place on the server, contents directly** | One order for everyone. The rules of [0016](0016-direct-messages-with-mls.md) stay | About 200 bytes for each message still go to the server |
| Nothing on the server | The server sees nothing of a message | A change to the group can overtake a message, which can't be read then. People can see different orders. Removals can't come first for sure |

For groups:

| Option | Gains | Costs |
| --- | --- | --- |
| **Through the server** | Each person sends once | Uses the server's bandwidth |
| Everyone to everyone | Nothing through the server | Up to nine times the upload for each person, and one blocked pair breaks the call |

## Decision

- WebRTC between the two devices, with the library that the app has already.
- The call keys and message keys stay as they are, and seal everything also on the direct way. The direct connection itself is not trusted,
  because the server introduces the two devices.
- Direct only between two people who accepted each other, and in a call only after answering, because it shows the internet address. The app asks
  before the first time, and a setting turns it off.
- Messages keep a numbered place in the server's line. Contents go through the server only when a device is missing.
- Files are deleted from the server once every device has them, and after 30 days at the latest.
- Groups go through the server.

## What follows

- Two ways for each call and message have to be built and tested.
- Someone with a sleeping phone gets most messages by way of the server.
- An app has to keep files on the device, because the server no longer does.
- The server can't end a direct call. The apps do.
