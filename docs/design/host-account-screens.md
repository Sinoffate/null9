# Accounts, for whoever runs the machine

**Status:** Proposals for [#521](https://github.com/Sinoffate/null9/issues/521), part of the
[moderation tools](../plans/moderation.md) that the project owner approved on 2026-12-30. The owner has not
seen these screens yet. What `security-engineer` still has to decide is [at the end](#what-security-has-to-decide).

The rules from [moderation screens](moderation-screens.md) and [screens for the host](host-screens.md) hold here too. "Host" means an
account that can host. Names in the pictures are examples.

## Rules for these screens

- **Only hosts know that the page is there.** Nobody else sees it, its number or its log, not even the owner of a server.
- **It opens no doors.** It shows no messages, and lets a host into no server that they are not in.
- **The commands on the machine go on working.** Whatever they do is in the same log.
- **No internet addresses,** and not when someone was last there.

## Finding it

"Accounts" is in the settings of a server, under "This machine". It is the same from every server on the machine. It has three tabs, so that it
stays one entry. The number of new reports for the host stands beside it in yellow.

## All accounts

![All accounts, with one of them open](desktop-accounts.png)

- **In the list:** name, username, how many servers, how much their files take, and when the account was made. A press on
  a heading sorts by it. The filter has "All", "Hosts", "Suspended" and "In no server".
- **One account** names the servers that it is in. It doesn't name channels, roles or other people there.
- **The state of the machine** is one line at the top, in the same words as ["Health"](host-screens.md#health), which it leads to.
- **Accounts tied to [the host's own login](own-login-screens.md)** say "Signs in with" and the name of that login. They have no "Set a new password" and no
  "Turn off the second step".

| Action | What the window says |
| --- | --- |
| Suspend | Signed out everywhere and out of any call within a second. Nothing is deleted |
| Sign out everywhere | They can sign in again with their password |
| Set a new password | Shown once. They choose their own at the next sign-in |
| Turn off the second step | Make sure that it is really them |
| Delete the account | How many messages and files go, and that it can't be undone. The username has to be typed |

## Before something serious

![Suspending an account, with the host's own password](desktop-accounts-suspend.png)

- **The password of the host** is asked for with the first serious action, and the second step after it if there is one. A tied account confirms in the browser. All five
  actions are serious, and so is opening a report.
- **For 10 minutes** it isn't asked again on this device. Closing the page ends that early.
- **Everything typed stays** when the password was wrong, except the password.

## Suspending

![The log, the last host, a new password, a suspended account, what the person sees, and someone who owns a server](desktop-accounts-states.png)

- **"Why"** is for hosts only, and can stay empty. The window says that the person doesn't see it.
- **The person** is signed out. At the next sign-in, with the right password, they read that the account is suspended, and the host's [contact](../self-hosting.md#say-who-runs-it). With
  a wrong one, they read the same as everyone.
- **In their servers,** they look offline. Nobody is told, because it concerns only the host and them. Their messages stay.
- **A server that they own** goes on. The window says so before it happens.
- **They can still ask** for a copy of their data or to have the account deleted, through that contact.
- **"Undo"** needs no question. The person signs in again by themselves.
- **The last account that can host,** and one's own, can't be suspended or deleted. The page says why in place of the buttons, and how to let
  someone else host.

## Reports that only hosts can read

![A report for the host, without the picture](desktop-accounts-reports.png)

These are the reports about harm to a child, about intimate images and about the owner of a server. Until this page is built, they are read [with
commands](../self-hosting.md#reports-that-only-you-can-read).

- **A notification,** "There is a report that only you can read", goes to each host, without anything about it. The window for reporting may then no longer say
  that nobody is notified. It still says that it can take days.
- **The picture or file is never shown here,** and can't be opened by mistake. Getting a copy, for the police or a hotline, stays a
  command on the machine.
- **Who sent it** is there, as the window for reporting said. Below the heading stands "Don't tell anyone who sent this".
- **"Hide"** takes it away from everyone at once and keeps it with the report. **"Suspend"** is the other thing that helps at once.
- **"What to do now"** opens the steps from the guide, inside the app: hide it, report it, keep it, ask a lawyer.
- **The end date** can be changed up to 730 days from now. Deleting a report early asks for its code to be typed.
- **Each opening is noted** in the report, with who and when.
- **A report about the host themselves** reaches the same host, if there is only one. The window for reporting warns of that.

## What hosts did

Every action of this page and of the commands, with who and when, for hosts only. Nobody can change or delete an entry. Opening a report is
in it, without what the report is about.

## On Android

![The list, one account, suspending, and a report](android-accounts.png)

## How long it stays

| What | Until |
| --- | --- |
| That an account is suspended, by whom and why | It is undone, or the account is deleted |
| What hosts did | A year. If the account it was about is deleted, the entry stays without its name |

## Keyboard and screen reader

- The list is a table with headings. Enter opens an account, and Escape closes it and returns to its line.
- "Suspended" is a word beside the name, and is read with it.
- Questions start on "Cancel". The password field is the first stop after the text.
- After suspending, the focus goes to "Undo", and "Dax is suspended" is read once.

## In the other interfaces

The page opens in the normal view.

## What it needs

| Needs | From the server |
| --- | --- |
| All accounts, in pages, with a search | Only for accounts that can host |
| Suspending, and undoing it | Ends every session, call and quiet connection within about a second. A reason of its own at sign-in, and a sentence for an older app |
| A short time in which the password isn't asked again | For one session, ended by the server too |
| The reports for hosts | The same as the commands give, without the file itself |
| The log of hosts | In pages. The commands write into it too |

## What Security has to decide

1. Is it right that an open report needs the password, and that 10 minutes pass before it is asked for again?
2. Should the app really never show or copy the reported file, or may a host open one about the owner of a server?
3. Does the person learn only at sign-in that they are suspended, or also on the devices where they were signed in? The screens show the same page in both cases.
4. Is a year right for what hosts did?
5. What happens to the devices and keys for [private messages](../direct-messages.md) of a suspended account?
