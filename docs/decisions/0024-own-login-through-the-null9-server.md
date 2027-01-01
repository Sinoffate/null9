# 0024: Let the Null9 server speak to the host's login service

**Status:** Proposed, 2026-12-30.

## Context

Some hosts have one login for all their services. People should use it for Null9, and lose their way in when they are removed there. An app runs on the person's
device and can't keep a secret, and every host has another address.

## Options

| Option | Gains | Costs |
| --- | --- | --- |
| **The Null9 server is the client. The app gets a one-time ticket through the person's own browser** | One address to register, tokens stay on the server, and the server can ask every hour | The server contacts the login service. A page and a ticket to build |
| The app is the client, and shows its token to the server | The server contacts it only for keys | The app would hold the tokens, and the server couldn't ask whether the person is still there |
| The server is the client, and the app just waits for it | Simplest | Someone who sends a friend the link gets into the friend's account. Ruled out |
| Trust a header from a proxy that does the login | No code | Anyone who gets around the proxy is anyone. Apps don't sign in through such a proxy. Ruled out |
| LDAP | Old and common | Null9 would see that password. Ruled out |

## Decision

- OpenID Connect with a code, PKCE and a client secret on the server. The address is set only on the machine.
- The account belongs to `iss` and `sub`, never to a name or email address. An existing account is tied only by someone who is signed in to it. The one exception is a one-time code from the host, after the login service was replaced.
- A sign-in, a tie and an approved step count only once the ticket is handed in by the app that started. The press on the page counts only from the browser that got it.
- A tied account has no Null9 password, and no session without a renewal token. At least one account that can host is never tied.
- Every session is renewed each hour. A "no" ends it. After 24 hours of silence it rests until the service answers again.
- Own login can be turned on only after a test in which the service refused a disabled person. Authelia passes only with one setting, and there a removal can take a day. The setup page says so.
- Serious steps need a fresh sign-in with `auth_time`, for that step only.

[Signing in with your own login service](../own-login.md) has the design.

## What follows

- For the first time the server's machine contacts another service by itself, if its host sets this up.
- Whoever runs the login service can become any tied person. The host is told.
- Roles from the login service are left out. They would let it hand out rights inside Null9, and need a decision of their own.
