# Hosting an evening from a PC

How someone can run a Null9 server on their own computer for one evening, without a domain, a certificate or an account anywhere. This is the
security design for "Host an evening from your computer" in the [plan for the host and tools](plans/host-and-tools.md).
**Nothing of it is built,** and a trial ([#644](https://github.com/Sinoffate/null9/issues/644)) decides whether it will be.
[Decision 0026](decisions/0026-evening-server-trusted-by-fingerprint.md) has the choice behind it. It builds on [guests](guests.md), so read that first.

## What people get

- "Host an evening" on Windows or Linux starts a small Null9 server. The host sends friends an invite, and they are in a call.
- Friends need no account. The invite ends after the evening, 24 hours later at most.
- When the evening ends, the server and everything on it are gone.

## The idea

It is the same Null9 server as always, with one account, the host's, and one voice channel. Everyone else is a guest, by the rules for guests. So calls are encrypted in the same way, and nothing about
who may do what is new. New are three things: how friends know that it is the right server, a door in the host's home network, and programs that listen on a PC with someone's whole life on it.

**What follows from the rules for guests:** friends can speak, listen and watch, and only the host can share a screen or a camera. If the host leaves the call, it ends for everyone after 60 seconds.

**The host's own app** signs in without a password. It starts the server, and gets its session through the pipe between the two.

## The invite

It is a piece of text to paste into Null9. A link that a browser opens would need a domain. It holds:

- up to 4 addresses with ports: the one that the router shows to the internet, and those in the home network and in Tailscale if the host leaves that on
- **the fingerprint of the server's certificate,** SHA-256, all of it
- a guest code with 128 random bits, for up to 10 people
- when it ends

**The invite is all that protects the way in.** Whoever has it can come in, and whoever can change it on its way can send a friend to another server. So the host should send it where only the friends read, and
the app says so. The call shows each arrival, and comparing the [call code](call-keys.md) shows whether everyone is in the same call.

**What a friend's app does with it:** it shows the addresses and asks first, because a stranger's invite could point at a machine in the friend's own home. It
takes ports from 1024 up only, tries each address once, and sends nothing before the fingerprint matched.

## Trust without a certificate from outside

- **A new key and certificate for each evening,** made with [rcgen](https://crates.io/crates/rcgen) (MIT or Apache 2.0). The name in it says nothing about the host. The key never leaves the computer and is deleted at the end.
- **The app trusts exactly that one certificate.** It uses TLS 1.3 with an empty list of authorities, and compares the fingerprint of the certificate that the finished connection has. Name, issuer and dates don't
  count, and a certificate that the rest of the internet trusts is refused too.
- **There is no "connect anyway".** A wrong fingerprint is an error: "This is not the server from the invite."
- **Every connection goes through one place in the code.** The app has several: requests, live updates, and the media library's own requests and its connection for setting up calls. The library makes some itself, so each has to be handed
  a client that checks. The [share part](../app/share_part/README.md), a program of its own that sends the host's screen, checks it as well. One that is forgotten must fail, and not go around: the address has no certificate that a normal client accepts.
- **The exception holds for this evening only.** Nothing about it changes how the app checks other servers, and there is no switch for it elsewhere.
- Voice and pictures have keys of their own, which are set up over the checked connection and [encrypted between the people](call-keys.md) on top.

## The door in the router

- **The app asks before,** and says what it opens and until when. Without a yes it only works in the same house and over Tailscale.
- **Two ports,** one for the checked connection and one for voice and pictures, with random numbers. Each leads to this computer and to nothing else. The database, and the inside
  addresses of the media server, are never open, also not in the home network.
- **For an hour at a time,** renewed while the evening lasts. If the computer crashes, the router closes them by itself. Some routers only know "for ever". The app then asks again, takes them away at the end, and
  otherwise the next time it starts. Until then they lead to a port where nothing listens.
- **It uses** [igd-next](https://crates.io/crates/igd-next) for UPnP and [crab_nat](https://crates.io/crates/crab_nat) for NAT-PMP and PCP, both MIT.
- **Anyone in a home network can pretend to be the router.** So the app only believes answers from the address that the computer uses as its way out, reads 64 KB at most, and goes to no other address that an answer names.
- **The app never changes a firewall by itself,** and doesn't ask for administrator rights. If Windows asks, the person decides.

**Will it work?** If the address that the router reports is itself a private one or shared (`100.64/10`), the app says that friends from outside can't get in. If it is a public one, the app says "probably": only the first friend can really
try it, because we have no company in the middle that could. Three settings of LiveKit follow from that:

- `use_external_ip` stays off, because it asks a public service. Instead `node_ip` is the address that the router reported, with `advertise_internal_ip` on for friends in the same house. Without `node_ip`, friends outside would be sent to an address in the host's home and hear nothing.
- The port for voice and pictures is the same inside and outside, because the media server names only one.
- **No helpers for anyone,** neither the friends' apps nor the host's app and [share part](../app/share_part/README.md). The media server [names public ones](https://github.com/livekit/livekit/blob/master/pkg/service/roommanager.go) when it has none of its own. So `stun_servers` is set to a port on `127.0.0.1` where nothing listens. The apps set an empty list as well, but the kit
  of the share part [takes the server's list](https://github.com/livekit/rust-sdks/blob/main/livekit/src/rtc_engine/rtc_session.rs) when its own is empty, so it sets that same port itself. If the trial shows that this isn't enough, the kit needs a patch. LiveKit's own helper (`turn`) stays off.

## Programs on someone's own PC

A server at home usually has a machine of its own. This one runs next to photos, passwords and saved sign-ins, and is open to the internet. So:

- **They can't read the person's files.** The server, the media server and the database run with rights to their own folder only: in an AppContainer on Windows, with Landlock and without new rights on Linux.
  If the trial shows that this can't be done, the feature isn't built. This is a condition and not a wish.
- **They start no other programs.**
- **The Null9 server and the database reach nothing** but each other and the media server on this computer. Friends connect to them, never the other way round. On Linux, Landlock
  does that for TCP, and for UDP only in new versions. So a filter for system calls (seccomp) takes UDP away from both. On Windows, their AppContainer gets no right to the network but on this computer, and for the server to take connections.
- **The media server can't be shut off as tightly.** It has to send voice to the addresses that friends' apps name, and one of these could be a machine in the host's home. Landlock can limit ports, and not addresses. What stays possible for a harmful guest is to have it send small
  packets for setting up a connection there, without seeing an answer. With `use_ice_lite`, it should never send first. The trial has to check that, and whether friends outside still get through.
- **They live as long as the app.** If it closes or crashes, the system ends them too, through a job object on Windows and the matching signal on Linux.
- **Only signed ones.** They come as a separate download, signed with the [release key](decisions/0006-signed-updates.md) like an update, with their version. The app checks the signature after the download and the files before each
  start, and starts only the version that belongs to it. If the app knows of a newer version, it asks to update before an evening. An old app that isn't allowed to look for new versions still hosts with old programs.
- **Nobody gets an answer without a code.** The start page that other servers have, making accounts and setup are off. Wrong codes count towards the limits for guests.
- **The app shows it all evening:** a line that says that this computer is open to the internet, until when, and "End evening". It keeps the computer awake during that time, and says so.

## What each learns about the others

| Who | Learns |
| --- | --- |
| Friends, and whoever else sees the invite | The host's home address on the internet, and those in the home network and Tailscale if they are in it |
| The host | The internet address of each friend, the name they typed, and when they came and went |
| Friends about each other | Name and voice. No address, because everything goes through the host's computer |
| The host's internet provider | That connections come in |
| The Null9 project, or any company | Nothing |

- **The app says it before,** to the host when they start and to each friend before they connect: "Ann's computer will see your internet address." An address tells roughly where someone lives. For friends that is usually fine, and with
  strangers the app advises against it.
- [Streamer mode](security-model.md#streamer-mode) hides the invite and all addresses.
- The host runs the server, and is in the call anyway. They get no way to hear a call that they aren't in.

## When it ends

It ends when the host says so, when the app closes, or at the set time. The app asks first if people are still there. Then, in this order:

1. Guests are told, and the call ends.
2. The ports in the router are closed.
3. The programs stop.
4. The folder of the evening is deleted: the database, log files, keys and the certificate.
5. The friends' apps delete their key, token, the fingerprint and the addresses. They do that at the set time also if they never heard of the end.

- **The folder** belongs to the person's account and nobody else on the computer can read it. It isn't in a place that gets synchronized or backed up, where the system lets us say so.
- **After a crash,** the app does steps 2 to 4 the next time it starts, before anything else. Until then the names that friends typed are still on that computer.
- **Deleted means deleted as files are.** Someone with the disk and the right tools might bring some of it back. There are no messages and no recordings in it, only names, times and used-up keys.
- **What stays:** recordings that someone made themselves, a line in the host's app that says when the evening was, and whatever the router and Windows wrote down.

An evening can't become a lasting server. Whoever wants that [sets one up](self-hosting.md) and invites people anew.

## What this does not stop

- **An invite that gets around.** Its first 10 users get in. The host sees them, can take them out, and can end the invite and make a new one.
- **Someone who floods the host's line.** They know the address now, and it often stays the same for weeks. Null9 can't help with that.
- **A hole in one of the programs.** It would get as far as their own folder. From the media server, it could also send to other machines in the home.
- **Malware on the host's PC.** It can do what the host can.

## How it is tested

1. Between friend and host, someone shows another certificate, one from a public authority for the same address, and the right one together with another key. All connections of the app are tried one by one, also the media library's. Nothing is sent.
2. A list from the network of everything that the app and the programs contact during an evening has only the router, the host and the friends on it. The friends' apps, the host's app and the share part are each checked by name, also while a screen is shared.
3. From outside and from the home network, only the two ports answer, and nothing without a code.
4. Each program tries to read a file in the person's own folder, and to start another program. The Null9 server and the database also try to reach another machine in the home network. All of it fails, on Windows and Linux. A guest's app names a machine in the host's home as its own address, and nothing arrives there.
5. The app is killed, and the computer loses power, during an evening. No program runs on, the ports close, and the next start leaves neither folder nor ports.
6. A made-up router sends huge answers, addresses of other machines, "for ever" only, and nothing. A second one pretends to be the router.
7. A changed, older and unsigned program is not started.
8. A friend outside and one in the same house hear each other and the host.
9. After the end, no typed name, address or key is found in the app's folders on either side.

## Before it is built

- **#644 says yes** to: the programs on Windows without administrator rights, shut off from the person's files and still able to talk to each other over `127.0.0.1` or a local socket, the media server that never sends first, and at least half of the group's homes reachable.
- [Guests](guests.md) are built and in use.
- **Still open:** which program ends the TLS connection on the PC, since Caddy does that on a normal server, and how the database is shut off on Windows. A local socket is the first choice. If it has to be a port, only on `127.0.0.1` and with a random password.
- The security review looks first at the check of the certificate in every connection, at the shutting off, and at the ports.
