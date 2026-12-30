# Signing in with your own login service

How a host with one login for all services, such as Authentik, Authelia or Keycloak, lets people use it for Null9. This is the
security design for "Sign in with your own login system" in the [plan for the host and tools](plans/host-and-tools.md).
**Nothing of it is built.** [Decision 0024](decisions/0024-own-login-through-the-null9-server.md) has the choice behind it.

## What people get

- "Sign in with ..." in the app opens the system's browser. The person signs in there, and Null9 never sees that password.
- Someone who is removed there is out of Null9 within an hour, or at once if the login service tells it.
- If the login service is down, people who are signed in stay in for a day, and the host has a way in that doesn't need it.

It uses OpenID Connect, the standard that these services share, with the library
[openidconnect](https://crates.io/crates/openidconnect) (MIT). Null9 writes none of the checks on signatures itself.

## Setting it up

- **Only on the machine.** The host writes the address of the login service and Null9's name there into `settings.env`, and the client secret into a file in
  `secrets/`. No page in the app can change them: whoever could would be able to sign in as anyone.
- **One login service** for a Null9 server, and only over `https`. A host with certificates of their own can name a file with the certificate authority to trust.
- **The Null9 server contacts it.** That is new: today the server's machine contacts nobody by itself. So it asks only that one host name, follows no
  redirects, waits 10 seconds at most and reads 1 MB at most. The [security model](security-model.md#what-the-app-contacts) has to say so when it is built.
- **A command tests it** before anyone depends on it. It goes through a sign-in, a renewal and a fresh sign-in, and says in plain words what the
  login service doesn't do. The feature stays off until that worked once.
- Null9 asks for the scopes `openid` and `offline_access`, and nothing more. Not the name, not the email address, not the groups.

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

**Why the ticket goes through the person's own device:** someone could start an attempt on their own device and send the link to a friend. If the
app only waited for the server, that friend's sign-in would open the account for the sender. Here the ticket arrives on the friend's device, where nobody has the
secret for it. The value in the page closes the other way round: whoever started the attempt knows `state` and could send the press themselves, and would get the ticket as the answer. So the way back is always `127.0.0.1` with a port, or the app's own link on Android. The server takes nothing else as a target, and never a whole address.
Android can hand such a link to another app. That app has no secret either.

**Nothing counts before the ticket is handed in with the secret.** That holds for all three uses: signing in, [tying an account](#which-account-it-is) and [a fresh sign-in](#steps-that-need-more). For the last two, the session that started the attempt has to hand it in. An answer of the
login service alone changes nothing.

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
- **Someone new** needs an invite, as today. The app sends it when the attempt starts, and the server checks it again when it makes the account. They pick a username and see the youngest age as
  everyone does. With `NULL9_LOGIN_NEW_PEOPLE=everyone`, no invite is needed for the account. **Until the server has its first account,** nobody can use the login service. That account is made with the setup code, or a stranger could be first.
- **Tying ends the Null9 password** of that account. Otherwise someone who was removed there would still get in with it. The app says so before. "Change password" is gone for tied accounts.
- **Tying also ends every session of the account,** and gives the app that did it a new one. The others have no renewal token, so someone who was removed at the service would stay in on another device. **A tied account never has a session without such a token.**
- **A second step in Null9 stays** if the person has one, and is asked after the login service. It protects them from whoever runs that service.
- **Deleting a Null9 account** deletes the tie. Changing the address of the login service makes all ties useless, because the ids belong to the old one. The command from above says so.
- **`untie-all`,** a second command, is for a new login service. It takes off all ties and **ends all sessions of those accounts,** because nobody would check them any more. It makes a code for each account with 128 random bits, which works once within 7 days and is stored
  only as a hash. The host hands them out. Someone signs in at the new service, and the code ties the account, but only together with the ticket and the second step if there is one. This is the only way to tie an account without being signed in to it.

## When someone is removed there

- **Each session has a renewal token** from its own sign-in. The server uses it once an hour, at a time spread at random.
- **If the login service says no** (`invalid_grant`), that session ends as if someone had signed it out: the live connection closes, and a call ends with a
  [change of keys](call-keys.md#when-someone-is-removed-by-a-moderator). OpenID Connect doesn't tell whether the person was removed or only signed out, so the app says
  "Your login service ended this sign-in".
- **At once:** the server also takes the [back-channel logout](https://openid.net/specs/openid-connect-backchannel-1_0.html) of the login service.
  [Authentik](https://docs.goauthentik.io/add-secure-apps/providers/oauth2/frontchannel_and_backchannel_logout/) sends it also when an account is deactivated. That address is open to
  the internet, so it takes 64 KB at most, checks the signature, the issuer, for whom it is, the age and that it has not seen this one, and answers everything else the same. A message
  with `sid` ends that session, and one with only `sub` ends all sessions of that person.
- **The account stays,** with its messages, until the person or the host deletes it. Only getting in has ended.
- **Renewal tokens are secrets.** They stand in the database sealed with a key from `secrets/`, like the keys for [two-factor sign-in](security-model.md#two-factor-sign-in). A session that ends deletes its own. If the
  login service gives a new one each time, the server saves it before it does anything else, and renews a session only once at a time.

## Steps that need more

Today, serious steps ask for the Null9 password again: updating the server, deleting an account, changing the second step, and [starting over](direct-messages.md) with private messages. An account that is tied has none, so the
app opens the browser once more, for a **fresh sign-in**:

- The server asks with `prompt=login` and `max_age=0`, and takes the answer only if `auth_time` is later than the start of the attempt, less 30 seconds for clocks that differ. **Without `auth_time` the answer is no.** Some services
  leave the person signed in and ignore the question, and that must not count.
- **The page in the browser names the step,** such as "Delete your Null9 account?"
- It must be the same `iss` and `sub` as the account's.
- The answer counts for one step, one session and 5 minutes, as `Purpose` does for the second step today. A sign-in for deleting an account can't update the server.
- The second step in Null9 is asked as well, if the person has one.
- One function answers "is this really them?" for all these steps. No step may ask for the password on its own, or tied accounts would either be stuck or slip through.

## When the login service is down

| What | Happens |
| --- | --- |
| People who are signed in | Stay in for 24 hours after the last renewal that worked. Then the session rests: its live connection closes, its call ends and it gets no answers. It goes on when the service answers again |
| Signing in, serious steps | Not possible, and the app says why |
| Someone who was removed there meanwhile | Is still in, for 24 hours at most. The host can [remove or ban](security-model.md) them in Null9 at once |
| The host | Has one account that keeps its Null9 password |

- **At least one account that can host keeps its password.** The server refuses to tie the last one, to delete it, and to take its right to host away. The app advises a long password, a second step, and to keep it for emergencies.
- **On the machine,** `reset-password` works as today. For an account that is tied, it also takes off the tie, and says so.
- An answer that is broken, late or not signed counts as "down", never as a yes and never as "removed".
- **On a [spare server](spare-server.md)** people have to get in too. So it gets the client secret and the key that seals the renewal tokens, as it gets `two-factor-key`. Its address has to be allowed at the login service as well.

## What is kept

| What | Where | Until |
| --- | --- | --- |
| `iss` and `sub` of a tied account | Database | It is untied or deleted |
| The renewal token of each session, sealed | Database | The session ends |
| An attempt, with the name of the device | Memory | 10 minutes, or it is used |
| When a sign-in ended because the service said so | Log of the server | 90 days |

These go into the table in [children's privacy](childrens-privacy.md) when it is built.

## What this does not stop

- **Whoever runs the login service can sign in as anyone who is tied,** also as a host. The same goes for someone who breaks into it. In private messages and calls, others then see
  [a new device](direct-messages.md) that nobody vouched for. Text channels show nothing. That is why the page for the host says to protect it at least as well as Null9.
- **The login service learns** when someone signs in, from which address, and that they have a session in Null9. It doesn't learn what they do there.
- **An hour is an hour.** For someone who has to be out now, remove them in Null9 too.

## How it is tested

1. Against real Authentik, Authelia and Keycloak: sign in, disable the person, and measure how long each of their devices stays connected, in a call too. The same with back-channel logout.
2. A made-up login service sends each kind of bad token: wrong signature, issuer, receiver, `nonce` and time, `none`, and one signed with the client secret. All are refused.
3. An attempt that was started on one device and finished in the browser of another gives neither a session. The same for tying and for a fresh sign-in. The one who started it also sends the press themselves, with `state`, and gets no ticket.
4. A ticket works once, not with another secret, and not after a minute. A target other than the two allowed is refused.
5. Two accounts can't get the same id, also when both ask at the same moment. A person with the same name or email address as a member gets no account of theirs.
6. After tying, the old Null9 password is refused at every address that takes one, and all sessions from before are over. No session of a tied account is without a renewal token.
7. A fresh sign-in is refused if `auth_time` is missing or old, for another step, another session and another person.
8. The service goes away for 25 hours and comes back. Nobody is signed out for good, and the host gets in all the time.
9. No log holds a code, token, ticket or secret.
10. A list of all addresses that ask for a password, taken from the code, shows that each uses the one function. A tied account can do each of these steps.
11. A server gives the app an address with `file:`, `http:` and an app's own scheme. Nothing opens.
12. Before the first account exists, a sign-in through the service makes none, also with `everyone`. The last host account with a password can't be tied or deleted, and can't lose the right to host.
13. After `untie-all`, no session of those accounts works, also not one that rested. A code is refused when it is used twice, after 7 days, without a ticket and without the second step.

## For whoever builds it

- Decide first whether each of the three services refuses to renew for a disabled person. If one doesn't, the setup page has to say that being removed there counts only through back-channel logout.
- The server's HTTP client has no TLS today. Adding it is a new dependency with a licence check.
- The security review looks first at the way back to the app, at tying, and at the one function for serious steps.
