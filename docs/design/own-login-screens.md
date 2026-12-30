# Screens for signing in with your own login service

**Status:** Proposals for [#757](https://github.com/Sinoffate/null9/issues/757). The project owner agreed to [the
feature](../plans/host-and-tools.md#sign-in-with-your-own-login-system) on 2026-12-30 and has not seen the screens yet. What is
allowed is set in [the security design](../own-login.md), which counts over this page. They follow its version in [pull request
773](https://github.com/Sinoffate/null9/pull/773), written after a trial with three login services. The server's half is
[#759](https://github.com/Sinoffate/null9/issues/759), the app's [#760](https://github.com/Sinoffate/null9/issues/760).

The rules from [main screens](main-screens.md) hold here too. Names, addresses and codes in the pictures are examples.

## Where to find them

The places follow [the map of the app](https://github.com/Sinoffate/null9/pull/675). Nothing is added to the main window.

| What | Where |
| --- | --- |
| "Sign in with login.example.org" | The form for joining a server, below the password |
| "Tie to login.example.org" | "Account" in the Null9 settings, under "Signing in" |
| Confirming a serious step | Where that step asks for the password today |
| Who is tied, for accounts that can host | "Accounts" in the settings of the server |

- **The app always shows the address** of the login service, and never a name that the server chose. A dishonest server could call itself anything.
- **Without a login service,** or on an older server, nothing of this page is there.
- **In streamer mode** the address is hidden, and the buttons say "your login service".

## Signing in

![The form for joining, with a second way to sign in below the password](desktop-own-login-join.png)

- **The button is there only where it works.** Once a complete address was typed and the field is left, the app asks the server what it offers. After an invite
  link, it asks only when the person has pressed "Go on". The button appears below the form, so that nothing moves under the pointer, and a screen reader says that it came.
- **The password stays first,** because at least one account always keeps one.

![The question before the browser opens](desktop-own-login-open.png)

- **Nothing opens without this question.** It has the address in its title and says who chose it.
- "Cancel" has the focus at first, so that a second Enter opens nothing.

![Waiting, the second step, no browser, no account, every failure, and a server that isn't set up](desktop-own-login-states.png)

- **"No account here is tied to this login"** never says that an account with the same name exists. It always says how someone who has an account gets back
  to it, with "I have a code" and the Null9 password. That is so on a server that is open to everyone too, so that nobody makes a second account by mistake.
- **A wrong password** gets the same answer for every account. The hint about the button is there on every server that has a login service, so it gives nothing away.
- **The second step** and a new username have five minutes after the browser. When they are over, the app says "Sign in again".

### Someone new

![Making an account with an invite and the login service](desktop-own-login-new.png)

- **The names and the youngest age come before the browser,** because afterwards there is only a minute. The server says at once if the username is taken.
- **If someone takes it in the meantime,** another one is enough, without the browser.
- On a server that is open to everyone at the login service, the same form is there without an invite.

## The page in the browser

![The page that asks for a press](desktop-own-login-page.png)

It has the look of the [page for invites](../../deploy/invite.html): one column, the system's own font, light or dark as the browser is set. It runs no scripts and loads nothing.

![Signing in, tying, a serious step, going back, a page that no longer works, and a misleading name](desktop-own-login-pages.png)

- **The title asks what the press does,** so that it is also the name of the tab and the first thing that a screen reader says.
- **The username is in the title** for tying and for serious steps. Someone who was sent a link sees that the account isn't theirs. For a plain sign-in the page can't know it yet.
- **The name of the device** was chosen by whoever started, so it is plain text, at most 40 characters, in a box of its own, after "the device that calls itself".
- **The press for a serious step does nothing by itself.** The page says so, and the last button is in the app.
- **There is one button.** Whoever did not start this closes the page. The button is an ordinary one in a form, so Enter and the space bar work, but it doesn't have the focus at first.
- **All failures look the same,** so that the page tells nobody which attempts exist.

![Signing in on Android: the form, the question, the page in the browser, and someone new](android-own-login.png)

On Android the page opens in the browser of the phone, never in a window inside Null9.

## Tying an account

![Signing in, under "Account"](desktop-own-login-account.png)

![What tying ends, before it happens](desktop-own-login-tie.png)

- **It says four things first:** the Null9 password stops working, all devices are signed out, whoever runs the login service can get in, and the person can't undo it alone.
- **The account stands at the top,** with its server, for people who have several.
- **The password comes last,** and with it the second step if there is one. Only then can the browser open.

![The account afterwards](desktop-own-login-tied.png)

- **"Change password" is gone** then. The second step in Null9 stays, and says what it is still good for.

![Wrong password, another account, the last host account, not finished, no answer, and other devices](desktop-own-login-tie-states.png)

- **The last account that can host and has a password** can't be tied. Its button is dimmed with the reason below it, and a screen reader reads both together.
- **Whatever fails, the password goes on working,** and the app says so.

## Confirming a serious step

![Deleting an account that has no password](desktop-own-login-step.png)

- **It stands where the field for the password stands today,** in every place that asks for one: deleting the account, updating the server, changing the second step, and starting over with private messages. It is one part in the code.
- **Three things have to happen:** confirming in the browser, coming back, and pressing the last button. So nobody deletes an account by going through a sign-in out of habit.
- **It says that the login service "may ask" for the password,** because a sign-in from the last minute counts.

![Confirmed, waiting, too late, not asked again, someone else, no answer, the second step, and other steps](desktop-own-login-step-states.png)

- **"It is you"** gives the time until which it counts. A screen reader says it once, and the focus moves to these words. The last button is the next stop of the Tab key, so an Enter too many deletes nothing.

## When the login service says no, or nothing

![A server that is paused](desktop-own-login-paused.png)

- **One sentence for both reasons:** "Your login service can't confirm your sign-in right now." It is true when the service is down, and when it answers with an error for only this person.
- **The channels aren't shown** while it is paused, because the server gives no answers. What was typed and not sent stays on the device.
- **A call on this server ends** when the pause begins. The line an hour before says so, and the others see that the person left, as for anyone.
- **Only this server is paused.** Its tab has a clock. The others go on.

![An hour before, the end of a sign-in, back again, and what a host sees](desktop-own-login-ended.png)

- **An hour before,** the app says it, if the server knows it that early. When the service gives an error for only one person, the pause comes without a warning.
- **"Your login service ended this sign-in"** is all that Null9 knows. It doesn't guess whether someone was removed.
- **For whoever can host,** one line is the same with every login service: removing someone there can take a while, so remove them in Null9 too if they have to be out now.
- **Nobody else** sees who is tied or paused. To others, a person who is paused looks offline.

![The account, tying, a serious step and a paused server on Android](android-own-login-account.png)

## After a change of the login service

![A code from the host](desktop-own-login-code.png)

- **The code comes before the browser,** for the same reason as the names of someone new. It is sent only afterwards, together with the sign-in.
- **"I have a code"** is on the message that the person was signed out, and on "No account here is tied to this login".
- **Hyphens, spaces and small letters** don't matter. The app knows the length, and says so before the browser opens.

![Signed out, a code that doesn't work, done, too short, another account, and the second step](desktop-own-login-code-states.png)

## Keyboard and screen readers

- Every question is a dialog with its title as the name. Escape is "Cancel", and the focus goes back to the button that opened it.
- Waiting, the end of an attempt and coming back are said once, without moving the focus while someone types elsewhere.
- When the app comes back from the browser, the focus is on what is next: the code, the words "It is you", or the first channel.
- On a phone, a sheet that opens during a call ends above mute, deafen and leave.
- Nothing is told by color alone. Each state has a sign and words.
- An address that is too long wraps, and is never cut off, because its end is the part that counts.

## What the app needs from the server

| What | For |
| --- | --- |
| Whether there is a login service, its host name, and whether it is open to everyone | The form |
| Whether the account is tied, and since when | "Account" |
| Whether this is the last host account with a password | The dimmed button |
| Until when a session goes on without a renewal | The line an hour before |
| Why a session ended: the service said no, the account was tied, or the service was changed | The words on the way out |
| Which accounts are tied or paused, only for accounts that can host | "Accounts" |

## Beyond the design

What these screens add to the security design:

- The page for a serious step only confirms who it is. The step itself needs one more press in the app.
- After the press, the app itself shows the page "Go back to Null9" on `127.0.0.1`. It has no secrets in it, and the address with the ticket doesn't stay in it.
- An account that is paused or tied is named to accounts that can host.
- The device's name ends after 40 characters.
