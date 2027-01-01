# 0029: Let the sender's app fetch link previews

**Status:** Accepted, 2026-12-31. Security chose who fetches in
[#471](https://github.com/Sinoffate/null9/issues/471), and confirmed the limits below in the review of
[#884](https://github.com/Sinoffate/null9/pull/884).

## Context

A link in a message can show the title, a few words and a picture of its page. Somebody has to
open the page for that, and the page belongs to a stranger. Whoever opens it shows the site
their internet address, and can be led to places that only they can reach.

## Options

| Option | Gains | Costs |
| --- | --- | --- |
| **The sender's app looks, once, and attaches what it finds** | Readers contact nobody. The server opens no links | The sender can forge a preview, and the site sees the sender's address |
| The server looks | One look for everyone, and nobody's address is shown | Any member could make the server open addresses in the host's own network |
| Each reader's app looks | Nobody can forge anything | The site learns who reads the message, and when |
| No previews | Nothing can go wrong | A link says little about where it leads |

## Decision

**When.** The app looks right after it sent the message. It never looks for someone who reads or
edits, for links in code or spoilers, or for the text of a poll, a form or a question about free times. It doesn't look if the person or the host
turned previews off, or if the system's environment names a proxy, because going around the proxy could show an
address that the person hides.

**Where.**

- Only `http` and `https`, on ports 80 and 443, without a name or password in the address.
- It looks the name up once and connects to the very address that it checked. If any address of
  the name is not public, it doesn't connect. That covers homes, this device, providers' shared
  addresses, test networks, multicast, and IPv4 inside IPv6. Addresses beside one of the device's own count
  as private too: the same /64 with IPv6, and the same /24 with IPv4. If the system doesn't name the device's own
  addresses, the app opens nothing.
- The certificate has to fit the name.
- It follows three redirects at most. Each one is checked like the first address, and none leads from `https` to
  `http`. The same goes for the picture.

**What it says.** No cookies, no page that it came from, no language and no scripts. The site sees the
person's internet address, the link, and that it was a Null9 link preview.

**How much.** Three links in a message, 10 seconds for each with its picture, the first 512 KB of a page and 5 MB of a
picture. It asks for nothing packed, and takes nothing packed. With "Load pictures by themselves" turned off, it leaves
the picture alone. The page is read beside the app, in an isolate of its own, so that no page can make the app stand still.

**What it takes.** The page's title and description become plain text of 200 and 300 characters, without
characters that hide or turn text around. The app decodes the picture and draws it again at 420 by 240
pixels or smaller. Only those pixels go to the server.

**What the server does.** It takes a preview only from the author, within 5 minutes, and for a
link that is in the text as a whole, not as a part of a longer one. It checks the outline of the picture and never decodes
it. It never opens a link. It keeps the newest 1,000 pictures of a server, which is 320 MB at most, and the newest 200 of
each person in it, so that nobody can push out everyone else's.

**What readers see.** The card names the site from the link in the text, never from the preview and never
cut short, and opens that link. All else on it is plain text. The app unpacks the picture itself, in Dart.

**Who can take it away.** The author, and whoever may delete the message. Previews are on at first, for people
and for servers.

## What follows

- A changed app can attach a false title or picture to a link. That is no more than anyone can write in
  the message itself, and the site's name stays true.
- Opening a link can have an effect, as with a link that works only once. The sender's app does that by itself now.
- The app gives up after 10 seconds on a site that starts a locked connection and never finishes it. Dart has no way to
  close such a connection, so it stays open, unused, until the site hangs up or the app ends.
- The app can't see how large its network is. Where a network with public IPv4 addresses is larger than a /24, the
  devices outside that part count as public.
- A proxy or VPN that is set only in the system's own settings isn't seen here. A VPN that carries all traffic
  carries this too.
- Private messages have no previews yet. If they get them, the sender's app makes them and they
  travel inside the sealed message.
- The server never learns to fetch pages for this. That would need a new decision.
