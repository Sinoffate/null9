# Signing in with your own login service

How a host with one login for all services, such as Authentik, Authelia or Keycloak, lets people use it for Null9. This is the
security design for "Sign in with your own login system" in the [plan for the host and tools](plans/host-and-tools.md).
**The server's part is built.** [The setup](self-hosting.md#sign-in-with-your-own-login-service) and [the requests](server-api.md#the-hosts-own-login-service) have pages of their own. The [app's part](https://github.com/Sinoffate/null9/issues/760) is not built yet.
A [trial](https://github.com/Sinoffate/null9/issues/758#issuecomment-8232962072) with all three
services tried what this design needs from them, and it follows what that found. [Decision 0024](decisions/0024-own-login-through-the-null9-server.md) has the choice behind it.

## What people get

- "Sign in with ..." in the app opens the system's browser. The person signs in there, and Null9 never sees that password.
- Someone who is removed there is out of Null9 within an hour, or at once if the login service tells it. With Authelia it can take [up to a day](#authelia).
- If the login service is down, people who are signed in stay in for a day, and the host has a way in that doesn't need it.

It uses OpenID Connect, the standard that these services share, with the library
[openidconnect](https://crates.io/crates/openidconnect) (MIT). Null9 writes none of the checks on signatures itself.

## Setting it up

- **Only on the machine.** The host writes the address of the login service and Null9's name there into `settings.env`, and the client secret into a file in
  `secrets/`. No page in the app can change them: whoever could would be able to sign in as anyone.
- **One login service** for a Null9 server, and only over `https`. A host with certificates of their own can name a file with the certificate authority to trust.
- **The Null9 server contacts it.** That is new: today the server's machine contacts nobody by itself. So it asks only that one host name, follows no
  redirects, waits 10 seconds at most and reads 1 MB at most. The [security model](security-model.md#what-the-app-contacts) says so.
- **A command tests it** before anyone depends on it, and the feature stays off until all of it worked. It says in plain words what the login service doesn't do. The host goes through this with a person made for the test:
  1. a sign-in and a renewal
  2. a fresh sign-in, **twice in the same browser,** more than 30 seconds apart. With `max_age=0`, Authentik passed the first and failed the second in the trial.
  3. **The host disables the test person,** and the command checks that the next renewal is refused. Nothing else shows a service that goes on renewing.
     A plain no (`invalid_grant`) passes. **A server error, as [Authelia](#authelia) gives, passes only if a renewal of a second person works within the same minute.** So the command asks for a second sign-in then. Otherwise a service that was simply down would pass.
- Null9 asks for the scopes `openid` and `offline_access`, and nothing more. Not the name, not the email address, not the groups. If the service sends them all the same, Null9 throws them away.

### What the host sets at the login service

Everywhere: a client with a secret, the code flow with PKCE (S256), Null9's exact address to come back to, and the two scopes. And:

| Service | Also needed |
| --- | --- |
| Authentik | A signing key, or it signs with the client secret, which Null9 refuses. The grant types `authorization_code` and `refresh_token`. The address for logout messages, with the method "Back-channel" |
| Keycloak | The address for back-channel logout, with "session required" and "revoke offline sessions". `profile` and `email` taken off the client's default scopes |
| Authelia | `access_token_signed_response_alg: RS256`, [or a removal there changes nothing](#authelia). A lifetime for `refresh_token` of more than a day, because the usual 90 minutes don't outlast a downtime. With people in a file, `watch: true` |

**The guide says two more things.** In Authentik, taking away access to the application isn't enough: the person has to be disabled or deleted there. And for someone who has to be out, remove them in Null9 too.

## Signing in

1. The app makes a random secret and keeps it. It starts an attempt at the Null9 server with a hash of the secret, and a port on its own device where it listens.
2. The Null9 server makes `state`, `nonce` and the PKCE secret, keeps them in memory for 10 minutes, and gives the app the address to open.
   **The app opens only `https`,** and shows the name of the host first: "Sign in at login.example.com?" A dishonest server could otherwise have it open a file or a program.
3. The person signs in, in the system's browser and never in a window inside the app. The login service sends the browser back to the Null9 server. There, `state` works once.
4. **The Null9 server shows a page:** "Sign in to Null9 on *name of the device*?", or [what else gets approved](#steps-that-need-more), with a button and a line that says to close the page if they did not just start this. Without
   it, a program on the same device could use a browser that is still signed in, without anyone noticing.
   **The press counts only from the browser that got the page:** the page has a random value for one use, once in the form and once in a cookie with `Secure`, `HttpOnly` and `SameSite=Strict`. Without both there is no ticket.
5. After the press, the server trades the code for the tokens, checks them, and sends the browser on to the app with a ticket that works once, for one minute.
6. The app hands in the ticket together with its secret, and gets an ordinary Null9 session.
7. **If only something from the person is missing,** the server uses up the ticket and says what it needs: the second step, another username, or the right code after [`untie-all`](#which-account-it-is). It keeps the finished sign-in for 5 minutes, because
   a minute is short for finding a phone. That is no session and opens nothing: it needs the app's secret each time, stays with the same `iss` and `sub`, and the server looks at the account anew before it gives a session.
   Wrong codes count towards the same limits as today, and the 5 minutes never start again.

**Why the ticket goes through the person's own device:** someone could start an attempt on their own device and send the link to a friend. If the
app only waited for the server, that friend's sign-in would open the account for the sender. Here the ticket arrives on the friend's device, where nobody has the
secret for it. The value in the page closes the other way round: whoever started the attempt knows `state` and could send the press themselves, and would get the ticket as the answer. So the way back is always `127.0.0.1` with a port, or the app's own link on Android. The server takes nothing else as a target, and never a whole address.
Android can hand such a link to another app. That app has no secret either.

**Nothing counts before the ticket is handed in with the secret.** That holds for all three uses: signing in, [tying an account](#which-account-it-is) and [a fresh sign-in](#steps-that-need-more). For the last two, the session that started the attempt has to hand it in. An answer of the
login service alone changes nothing.

**What the app offers before that:** the server names the host of its login service in what strangers can read already, next to who runs it. So "Sign in with login.example.com" shows only where it exists. The app asks for it once someone typed a whole address and left the field.
With an address from an invite link, it asks only after their press, as today. It shows the host from the address it would open, never a name that the server chose, and letters outside ASCII in their encoded form (`xn--`).
If the address to open later has another host, the app stops. In streamer mode it hides the host's name, as it hides the address of the server.

**Limits:** 20 attempts an hour from one address, and 1,000 that wait at the same time.

**The server checks** the signature with the keys of the login service, the issuer, that the token is for Null9, the time, and the `nonce`. It takes only signatures with a public
key (RS256, ES256, EdDSA), never `none` or one made with the client secret. An unknown key makes it ask for the keys again, once a minute at most.

The page and all answers on this way carry `Cache-Control: no-store` and `Referrer-Policy: no-referrer`. The page loads nothing from elsewhere, runs no scripts and can't be put in a frame. The code from step 3 can end up in the
log of a proxy in front of Null9. It is worth nothing there: it works once, and only with the client secret and the PKCE secret.

## Which account it is

- **The fixed id decides,** `iss` and `sub` together, compared byte by byte. Never a name or an email address, which could belong to someone else later.
- **One id has one account,** and one account one id. The database enforces both.
- **Someone who has an account** ties it while signed in, with their Null9 password and their second step if they have one. The app shows which account gets tied. The other
  way round, "we found an account with your name", does not exist.
- **Someone new** needs an invite, as today. They pick a username and a display name and see the youngest age before the browser opens. The app sends these when the attempt starts, and the server says at once if the invite isn't valid or the username is taken. It answers about the username only with a valid invite, where one is needed.
  It keeps and reserves nothing of it. The app sends all of it again with the ticket, and only that counts. If someone took the username meanwhile, the person picks another without the browser. With `NULL9_LOGIN_NEW_PEOPLE=everyone`, no invite is needed for the account. **Until the server has its first account,** nobody can use the login service. That account is made with the setup code, or a stranger could be first.
- **Tying ends the Null9 password** of that account. Otherwise someone who was removed there would still get in with it. The app says so before. "Change password" is gone for tied accounts.
- **Tying also ends every other session of the account.** They have no renewal token, so someone who was removed at the service would stay in on another device. **A tied account never has a session without such a token.**
- **The session that ties goes on, with a new token.** A device for private messages is bound to its session, so a new one would cost the person their conversations there. In one step, the server checks that the account isn't tied yet, saves the tie and the renewal token,
  gives the session its new token and deletes all others. Then it closes every live connection of the account, this device's too. The old token is dead at once, wherever it was in use. If the answer gets lost, the person signs in again as on a new device.
- **A second step in Null9 stays** if the person has one, and is asked after the login service. It protects them from whoever runs that service.
- **Deleting a Null9 account** deletes the tie. Changing the address of the login service makes all ties useless, because the ids belong to the old one. The command from above says so.
- **`untie-all`,** a second command, is for a new login service. It takes off all ties and **ends all sessions of those accounts,** because nobody would check them any more. It makes a code for each account with 128 random bits, which works once within 7 days and is stored
  only as a hash. The host hands them out. Someone types the code, signs in at the new service, and the app sends the code with the ticket, never when the attempt starts. It ties the account, but only together with the ticket and the second step if there is one. Setting a new password with `reset-password`, or tying the account in another way, makes its unused code worthless. This is the only way to tie an account without being signed in to it.

## When someone is removed there

- **Each session has a renewal token** from its own sign-in. The server uses it once an hour, at a time spread at random.
- **If the login service says no** (`invalid_grant`), that session ends as if someone had signed it out: the live connection closes, and a call ends with a
  [change of keys](call-keys.md#when-someone-is-removed-by-a-moderator). OpenID Connect doesn't tell whether the person was removed or only signed out, so the app says
  "Your login service ended this sign-in".
- **After someone signs out at the service,** the renewal token goes on working in all three. So only the message below ends the session then.
- **At once:** the server also takes the [back-channel logout](https://openid.net/specs/openid-connect-backchannel-1_0.html) of the login service.
  [Authentik](https://docs.goauthentik.io/add-secure-apps/providers/oauth2/frontchannel_and_backchannel_logout/) sends it also when an account is disabled or deleted, and Keycloak only when someone signs out or the host ends the sessions. Authelia 4.39 has none. That address is open to
  the internet, so it takes 64 KB at most, checks the signature, the issuer, `typ`, for whom it is, that it has not ended, and that it has not seen this one before then, and answers everything else the same. A message
  with `sid` ends that session, and one with only `sub` ends all sessions of that person. If the service never named the sign-in of
  a session, one with `sid` makes the server renew that person's session at once, because the message may be about another device.
- **The account stays,** with its messages, until the person or the host deletes it. Only getting in has ended.
- **Renewal tokens are secrets.** They stand in the database sealed with `two-factor-key` from `secrets/`, like the keys for [two-factor sign-in](security-model.md#two-factor-sign-in), but each for its own purpose and session: one that is moved to another row, or read as the key of an authenticator app, doesn't open.
  Without that key, own login can't be turned on. A new key seals both tables in one step. A session that ends deletes its own. If the
  login service gives a new one each time, the server saves it before it does anything else, and renews a session only once at a time.
- **If the person is just proving anew who they are,** a message about their own session doesn't end it at once. Authentik ends the sign-in from before when someone signs in anew in the same browser, and says so before the browser is back. Without this, every
  [serious step](#steps-that-need-more) would sign the person out. The server renews at once instead, which ends the session if they were removed. It belongs to the new sign-in from the moment the app hands that in. Otherwise it ends after 10 minutes, and starting again puts nothing off.
  A message about all of someone's sessions always counts at once. Two apps that signed in through the same browser share a sign-in there, so the other one is signed out.
- **If the answer to a renewal gets lost,** the server tries once more with the same token. A service that had already replaced it may then end the whole sign-in, and the person signs in again. That can't be avoided, and is rare.

### Authelia

Authelia 4.39 goes on renewing for someone who was disabled or deleted. Only with signed access tokens does it look the person up, and then it answers `500`, as if it were broken. So:

- **Without that setting the test command fails,** and own login can't be turned on.
- **A `500` for one person while the service works for others** makes their session rest. That is the case when three renewals within 15 minutes got a server error, the keys of the service could be fetched, and a renewal of another account worked in the same time. So the person is mostly out after little more than an hour.
- **If no other account renewed in that time,** nothing tells the two apart, and the session rests after 24 hours, as [when the service is down](#when-the-login-service-is-down). **In a small or quiet group that is the usual case.** So the setup page puts it first and not in small print: "To remove someone, remove them in Null9 too. With Authelia alone, they can stay in for up to a day."
- A resting session is not over, so a mistake here costs nobody more than a pause. But if the person is enabled again, it goes on.

## Steps that need more

Today, serious steps ask for the Null9 password again: updating the server, deleting an account, changing the second step, [starting over](direct-messages.md) with private messages, [giving a server away](server-api.md#giving-a-server-away), and [deleting a server](server-api.md#deleting-a-server). An account that is tied has none, so the
app opens the browser once more, for a **fresh sign-in**:

- The server asks with `prompt=login` and `max_age=30`, and takes the answer only if `auth_time` is at most 60 seconds before the start of the attempt: 30 for `max_age`, and 30 for clocks that differ. **Without `auth_time` the answer is no.** Some services
  leave the person signed in and ignore the question, and that must not count.
- **Not `max_age=0`,** which looks stricter. In the trial, Authelia then asked for the password again without end, and Authentik asked only once in each browser session. With 30, all three asked each time when the last sign-in was older than that.
- So someone who signed in at the service less than a minute ago may not be asked again. That is as fresh as we need.
- **The page in the browser names the step and the account,** such as "Delete the Null9 account ann?" So does the page for tying: "Tie your login to the Null9 account ann?" Someone who was sent a link then sees that it isn't their account. It shows the username and never the display name, and
  the name of the device as plain text, shortened, because whoever started the attempt chose it.
- It must be the same `iss` and `sub` as the account's.
- The answer counts for one step, one session and 5 minutes, as `Purpose` does for the second step today. A sign-in for deleting an account can't update the server.
- The second step in Null9 is asked as well, if the person has one.
- One function answers "is this really them?" for all these steps. No step may ask for the password on its own, or tied accounts would either be stuck or slip through.

## When the login service is down

| What | Happens |
| --- | --- |
| People who are signed in | Stay in for 24 hours after the last renewal that worked. Then the session rests: its live connection closes, its call ends and it gets no answers. It goes on when the service answers again. The app says "Your login service can't confirm your sign-in right now", and offers to [sign in anew](#a-session-that-rests). An hour ahead it says when that will be |
| Signing in, serious steps | Not possible, and the app says why |
| Someone who was removed there meanwhile | Is still in, for 24 hours at most. The host can [remove or ban](security-model.md) them in Null9 at once |
| The host | Has one account that keeps its Null9 password |

- **At least one account that can host keeps its password.** The server refuses to tie the last one, to delete it, and to take its right to host away. The app advises a long password, a second step, and to keep it for emergencies.
- **On the machine,** `reset-password` works as today. For an account that is tied, it also takes off the tie, and says so.
- **For the hour ahead,** the server tells a session only its own time, and never why. Someone who was removed sees it too. That is all right: they can't put it off without a sign-in that works, and would notice soon anyway. A session that rests because of [a server error for one person](#authelia) gets no warning.
- An answer that is broken, late or not signed counts as "down", never as a yes and never as "removed". The one exception is [a server error for one person](#authelia).
- **On a [spare server](spare-server.md)** people have to get in too. So it gets the client secret, as it gets `two-factor-key`, which also seals the renewal tokens. Its address has to be allowed at the login service as well. After a spare is removed, the host has to do [the steps at the login service](self-hosting.md#remove-a-spare),
  because whoever has the old copy can read the tokens in it.

### A session that rests

Someone can sign in anew before the service has confirmed the old sign-in. If the app also shows the token of the resting session, and the same account with the same `iss` and `sub` signed in, that session goes on with a new token and a new renewal token, and keeps its private messages.
**A resting session's token may do nothing else.** A session that was ended stays ended, with a new one after it.

## What is kept

| What | Where | Until |
| --- | --- | --- |
| `iss` and `sub` of a tied account | Database | It is untied or deleted |
| The renewal token of each session, sealed | Database | The session ends |
| An attempt, with the name of the device | Memory | 10 minutes, or it is used |
| A finished sign-in that waits for a code or a username, with its renewal token | Memory | 5 minutes, or it is used |
| Which session belongs to which sign-in at the service, and when that was last confirmed | Database | The session ends |
| Why a session ended, with the hash of its token, so that the app can say it. Not whose it was | Database | 90 days |
| The code of `untie-all`, as a hash | Database | It is used, or 7 days |
| That some sign-in ended because the service said so, without whose | Log of the server | Newer entries replace it |

What is about a person is also in the table in [children's privacy](childrens-privacy.md).

## What this does not stop

- **Whoever runs the login service can sign in as anyone who is tied,** also as a host. The same goes for someone who breaks into it. In private messages and calls, others then see
  [a new device](direct-messages.md) that nobody vouched for. Text channels show nothing. That is why the page for the host says to protect it at least as well as Null9.
- **Anyone who knows the server's address** can read the host name of its login service. They could also see it by starting a sign-in.
- **The login service learns** when someone signs in, from which address, and that they have a session in Null9. It doesn't learn what they do there.
- **An hour is an hour.** For someone who has to be out now, remove them in Null9 too.

## How it is tested

1. Against real Authentik, Authelia and Keycloak: sign in, disable and delete the person, and measure how long each of their devices stays connected, in a call too. The same with signing out there, and with back-channel logout. Again for each new main version of the three.
2. A made-up login service sends each kind of bad token: wrong signature, issuer, receiver, `nonce` and time, `none`, and one signed with the client secret. All are refused.
3. An attempt that was started on one device and finished in the browser of another gives neither a session. The same for tying and for a fresh sign-in. The one who started it also sends the press themselves, with `state`, and gets no ticket.
4. A ticket works once, not with another secret, and not after a minute. A target other than the two allowed is refused.
5. Two accounts can't get the same id, also when both ask at the same moment. A person with the same name or email address as a member gets no account of theirs.
6. After tying, the old Null9 password is refused at every address that takes one, and all sessions from before are over. No session of a tied account is without a renewal token.
7. Fresh sign-ins work several times in the same browser, with all three. One is refused if `auth_time` is missing or old, for another step, another session and another person.
8. The service goes away for 25 hours and comes back. Nobody is signed out for good, and the host gets in all the time.
9. No log holds a code, token, ticket or secret.
10. A list of all addresses that ask for a password, taken from the code, shows that each uses the one function. A tied account can do each of these steps.
11. A server gives the app an address with `file:`, `http:` and an app's own scheme. Nothing opens.
12. Before the first account exists, a sign-in through the service makes none, also with `everyone`. The last host account with a password can't be tied or deleted, and can't lose the right to host.
13. After `untie-all`, no session of those accounts works, also not one that rested. A code is refused when it is used twice, after 7 days, without a ticket, without the second step, and after a new password was set.
14. A made-up service answers `500` for one person and renews others: that session rests within 20 minutes. It answers `500` for everyone, or only one account exists: nobody rests before 24 hours. Then it works again, and the sessions go on.
15. A sign-in that waits for the second step gives nothing without the app's secret, after 5 minutes, after a second use, or when the account was deleted, untied or got a new second step meanwhile. Wrong codes run into the limit, also over several sign-ins.
16. A taken username is told only with a valid invite, where one is needed. Someone new who loses their username to another person picks a new one, and the invite is used once.
17. The test command fails for a service that goes on renewing for a disabled person, one that asks only once in a browser session, one without `auth_time`, and one that answers everyone with a server error.

## For whoever builds it

- Nobody has tried people in LDAP or another directory, a second step or passkey at the service, and lifetimes over more than a minute.
- The server was tried with Authentik 2026.11.1, Authelia 4.39.28 and Keycloak 26.8.4 on 2026-12-31: the test command, tying, signing in, a serious step, renewing, a restart, and disabling someone. Their devices were out at the next renewal with Keycloak, at once with Authentik, and after the third with Authelia, while
  someone else's renewals worked. That was with the server of this repo and a real browser, but without a call.
- The security review looks first at the way back to the app, at tying, and at the one function for serious steps.
