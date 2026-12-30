# 0026: Trust an evening's server by the fingerprint in its invite

**Status:** Proposed, 2026-12-30.

## Context

Someone wants to host an evening from their PC, without a domain. Certificates that everyone trusts are for names or lasting addresses, and
getting one means asking an outside service. We allow no company in the middle. The friends' apps still have to know that they reached the right computer.

## Options

| Option | Gains | Costs |
| --- | --- | --- |
| **A certificate for the evening, with its fingerprint in the invite** | Nobody outside is needed. As safe as the way that the invite was sent | The app has to check it in every connection, also in the media library's |
| Take whatever certificate the first connection shows | A shorter invite | Someone in the middle at that moment stays there. Ruled out |
| No encryption to the server, because calls are encrypted anyway | Simple | Guest codes and names go in the open, and the keys for the call are set up over it. Ruled out |
| A certificate from outside for a name that we give out | Nothing special in the app | We would run a service that knows who hosts when. Ruled out by our rules |
| A company that passes everything on | Works behind every router | It learns who talks to whom, and costs money. Ruled out by our rules |
| Tailscale only | No open ports | Everyone needs an account there. It stays as one of the ways |

## Decision

- Each evening has its own key and certificate. The app trusts exactly the one whose fingerprint stands in the invite, and offers no way around.
- Everyone but the host is a guest, and the server lasts for 24 hours at most.
- Ports in the router open only after a yes, for an hour at a time, and close at the end.
- The programs can't read the person's files. Without that, it isn't built.
- At the end, everything is deleted.

[Hosting an evening](../host-an-evening.md) has the design.

## What follows

- Homes that share an internet address with others can't host for friends outside, except over Tailscale. The app says so.
- Friends learn the host's home address. The app says so before.
- There is one more way that programs of ours are installed and started, and one more package to sign for each version.
- The trial in [#644](https://github.com/Sinoffate/null9/issues/644) can still end this.
