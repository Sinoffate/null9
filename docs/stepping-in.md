# Stepping in for an owner who is away

How a server goes to a member whom its owner picked, if the owner is away for months. This is the security design for "Someone who can step in" in the
[plan for newcomers and stepping in](plans/newcomers-and-stepping-in.md#someone-who-can-step-in), which has the rules that the project owner approved. **It is built, and the app shows it behind the switch for what comes after 0.5.0.** Whoever has a part in it already, as the owner, the stand-in or the old owner, sees it without the switch too. [The interface](server-api.md#a-stand-in-for-the-owner) has the requests.
[Decision 0030](decisions/0030-step-in-with-a-way-back.md) has the choice behind it.

| Word | Meaning |
| --- | --- |
| **Owner** | The one account that owns a server in Null9. Not the same as the host, who runs the machine |
| **Stand-in** | The member whom the owner picked, and who said yes |
| **Day** | 24 hours in which the Null9 server ran, [counted by itself](#counting-days) |

## The idea

1. The owner picks a stand-in, and how long to wait: 30, 60 or 90 days. The stand-in says yes.
2. Once the owner wasn't there for that long, the stand-in can press "Step in". Then 14 more days begin, and the owner gets notices.
3. If the owner opens Null9 at any time before the end, everything starts anew.
4. After the 14 days the stand-in is the owner. For 30 more days, the old owner can take the server back.

**Every doubt counts for the owner.** If the server can't tell whether the owner was there, or how long ago, the wait gets longer and never shorter.

## What can go wrong

| Danger | Answer |
| --- | --- |
| The owner was there, and the server didn't notice | [Three signs count](#a-sign-of-the-owner), notices come for 14 days, and there is [a way back](#the-way-back) |
| A phone in a drawer looks like an owner who is there, and nobody can ever step in | [Waiting for messages is no sign](#a-sign-of-the-owner) |
| Days are skipped by a wrong clock, an old backup or another machine | [Counted without a clock, and anew](#counting-days) after a backup, a move or a takeover |
| Someone stole the stand-in's account | Password and second step, 14 days of notices to three sides, and the way back |
| Someone stole the owner's account | [They gain nothing new by this](#when-an-account-was-stolen), and the host can help |
| The new owner shuts the old one out | [The server refuses it for 30 days](#the-way-back), whatever the app shows |
| The new owner gets at the old one's messages | [There is no way to them](#what-the-new-owner-gets) |

## Picking a stand-in

- **Only the owner can, and only a member** with an account on this server. Not a guest or a visitor from a [linked server](linked-servers.md). One stand-in for each server.
- **The owner proves who they are** with the password and, if they have one, the second step. So does the stand-in, when they say yes.
- **The stand-in needs a second step,** and can't say yes or step in without one. Otherwise their password alone would be worth a whole server. The owner doesn't need one: a rule like that could keep the rightful person from taking the server back. The page recommends it to them.
- **The page says what it means,** before the yes of either side: "Ben will be able to read every channel, also the hidden ones and what was written there before. Not your private messages."
- **The question waits 14 days,** and there is one at a time. An owner can ask 5 times a day.
- **Both can end it at any time,** without a password, because ending it takes nothing from anyone. It also ends when the stand-in leaves, is kicked or banned, or deletes their account, and when the server gets another owner in any way.
- **Who sees it:** the owner and the stand-in, and whoever may read the log, which has each step.

## A sign of the owner

**Three things count as a sign,** on any device of theirs. Nothing else does.

| Sign | Who notices |
| --- | --- |
| Signing in, and every step that took the password | The server |
| Sending a message in a channel, or joining a call | The server |
| Using the app: its window is in front, and they press a key, click or touch in it | The app, which then says "I'm here" |

- **"I'm here" is a request of its own,** `POST /me/here`, with the sign-in token and nothing in it. The app sends it when it is used for the first time after it started or came to the front, and then once an hour at most. If it doesn't arrive, the app tries again until it does.
- **It goes out for everyone,** also for people who never heard of a stand-in and on a server without one. The app can't know who will pick one, and a
  device that stays silent could cost an owner their server. It hears that something was pressed, and not what. What someone does with a screen reader counts
  as well, and keys that only the system hands on, such as those for push to talk over a game, don't. A press on a notification doesn't count by itself
  either, because it lands outside the window. The next one in the window does.
- **The app keeps two things on the device:** which notices about it were closed, and on which servers this person is the stand-in, to say once that it has ended. Both are ids, and only
  for the account that used the app last.
- **These are no sign:** the [quiet connection](server-api.md#the-quiet-connection-for-phones) of a phone, an open `/live` connection, an app that started with the computer, a widget, a notice that was shown, and any request that the app makes by itself. So `sessions.last_used_at` can't be used. All of these move it.
- **It counts for every server that they own here,** whichever one they look at. An app that is signed in at several addresses says it to each of them.
- **An older app never says it.** So the owner can pick only from an app that does, and the page lists their other devices that never said it: "Null9 on your phone can't tell yet that you are there. Update it, or open it once." Messages, calls and signing in count from there all the same. An older app doesn't show the notices either.
- **The server keeps no time.** A sign sets the count to zero, and only for owners who have a stand-in. Of everyone else it keeps only, for each device that is signed in, a yes or no: did this app ever say it? The host could work out from an owner's count when they were last there, as they can for everyone from the sign-ins.
- **The stand-in learns nothing of it.** Before the button is there, the server answers "not yet", without a number. Only the owner sees the count.

## Counting days

- **The server counts hours in which it ran,** with a clock that only goes forward and that nobody can set. After each full hour it adds one to the count in the database. 24 of them are a day. All three periods count like this: the wait, the 14 days and the 30 days.
- **The date and time of the machine are never asked.** A wrong clock, or one that jumps, changes nothing.
- **A restart loses up to an hour,** and a server that is off counts nothing. On a PC that runs 8 hours a day, 30 days take three months. The page tells the owner so when picking.
- **It counts only while the door is open:** not on a [spare server](spare-server.md) that isn't in charge, nor while it is taking over.

**All periods start anew when the data may be from another time:**

| What happened | Where it is done |
| --- | --- |
| A restored backup | `deploy/restore.sh`, in the same step that deletes the sign-ins, before the server sees the data. A backup from an older version may not have the table yet |
| A takeover by a spare, and a [move](move-server.md) | `prepare` in `server/src/spare/opening.rs`, **also for a planned one.** So it stands before the part that only the others need |

What starting anew means depends on how far it was:

- **While the question waits for an answer:** it gets all 14 days again. The owner is asked below too, because they may have taken it back since.
- **While waiting:** the count is zero.
- **In the 14 days:** they are called off, and the wait begins at zero. The stand-in has to press again.
- **In the 30 days:** the old owner gets all 30 again.

**A backup can bring back a stand-in whom the owner had removed.** So after each of these, the app asks the owner once when they open it: "Ben is your stand-in. Is that still right?" At the shortest, they have 44 days to say no. On a server with spares, ending it, stopping it and taking the server back wait for a spare, [as a ban does](spare-server.md#removals-that-were-not-copied-yet).

## Stepping in

1. The stand-in presses "Step in", and proves who they are. The server checks that the time is over.
2. **The 14 days begin.** The owner gets a notice on every device at once, then every 3 days, and on the last day. The administrators see that it runs, and the stand-in gets a notice on all devices too, in case it wasn't them.
3. **Any sign of the owner calls it off,** and the wait starts at zero. The owner sees what happened, and doesn't have to press anything. The stand-in and the administrators read "The owner is back".
4. The stand-in can call it off as well. Administrators have no button for it. If the account was stolen, they can kick it, which ends everything.
5. **After the 14 days the server changes the owner by itself,** in one step that first looks again at everything: the same owner, the same stand-in, still a member, not in a timeout, a second step still on, and still signed in on at least one device. If one of the last three is missing, it waits.
6. Everyone on the server sees a line that says who took over from whom. The log has it too.

**A sign and the change of owner can come at the same moment.** Both take the same lock, so one of them is first. If it is the sign, nothing happens. If it is the change, the owner has the way back.

## The way back

For 30 days after the change, the server itself refuses these, for the new owner and everyone else:

| Refused | Where |
| --- | --- |
| Kicking or banning the old owner | In `members::remove_member`, which all ways to remove someone use. Only leaving oneself and deleting one's own account go on |
| Deleting the server | `POST /servers/{server}/delete` |
| Giving it to anyone but the old owner | In the one function that changes the owner |
| Picking a stand-in of one's own | Where one is picked |

- **Taking it back** is one press with the password, and the second step if they have one. It needs no permission on the server, so a timeout or a lost role doesn't stop it. It works only for the account that owned the server before, and only once.
- **Afterwards there is no stand-in.** The other one is a member again, with the roles they have. What they changed stays changed.
- **The new owner can give it back** earlier. That is also the way out for someone who doesn't want it.
- **If the new owner deletes their account** in this time, the server goes back to the old owner. Otherwise they could neither give it away nor leave, and anyone has to be able to delete their account.
- **If the old owner leaves the server or deletes their account** in this time, the way back ends. The app says so before.
- After the 30 days, the old owner is a member like any other, and what was kept for the way back is deleted.

## What the new owner gets

**They get the server, and nothing of the person.** Owning a server is one field in the table `servers`. The change writes that field and no other, and moves [reports about the new owner](security-model.md#reports) to the host, as today.

| The new owner gets | They never get |
| --- | --- |
| Every channel, also hidden ones, with what was written there | The old owner's account, password, second step or sign-ins |
| Roles, permissions, members, bans, invites and the log | Their private messages. Those are sealed for their devices, and no key for them is on the server |
| The reports that moderators handle. Those about the old owner stay with the host | The keys of their devices, or their name in a call. [Call keys](call-keys.md) belong to a device, not to a role |
| | Their settings, status and friends |
| | The right to host, updates, backups, or anything else on the machine |

- **An owner who can also host** loses only the server in Null9. Their account keeps the right to host, and the new owner doesn't get it. If nobody is left who looks after the machine, a [page to print](plans/newcomers-and-stepping-in.md#someone-who-can-step-in) is the help for that.
- **No answer of the server has a rule "or the one who owned it before",** other than for the way back.

## When an account was stolen

- **The stand-in's:** the thief needs the password and the second step, and the owner to be away for the whole wait. Then the real stand-in, the owner and the administrators have 14 days to notice. Afterwards the old owner can still take it back.
- **Only a device of the stand-in's:** that isn't enough, because each step asks for the password and the second step.
- **The owner's, with the password:** the thief owns the server already. They can keep the stand-in away by being there, and after a change they could take the server back. The stand-in is no cure for that. The host is, with the two commands below.
- **Only a device of the owner's:** the thief can keep the count at zero or remove the stand-in, and the log shows it. They can't pick a new one, and they can't give the server away either, because [that asks for the same proof](server-api.md#giving-a-server-away).
- **The owner lost the password:** opening the app still counts as a sign. For the way back, the host gives them a new password with `reset-password`.

**Accounts tied to the host's own login service** have no password in Null9. They prove who they are with a [fresh sign-in there](own-login.md), by the same function as for all such steps. Someone who was removed there can't sign in any more, and their devices are signed out. So a stand-in who was removed doesn't become the owner, once Null9 has [noticed the removal](own-login.md).

**For the host,** there is a new command: `null9-server give-server <server> <username>`. It is for when nobody was picked, or an account was stolen. It works on the machine only, shows what it will do, asks for the name of the server once more, and ends the stand-in and any way back. The log and the line for everyone say that the host did it.

## What this does not stop

- **Notices reach only a device that is signed in.** A sign-in ends after 30 days without use, so an owner whose devices were all off gets none. Null9 has no email address of anyone. At the shortest, they have 30, 14 and 30 days.
- **A server that nobody could reach** still ran, so its days count. The 14 days of notices begin only when the stand-in gets through.
- **A new owner can do harm in the 30 days:** delete channels, change roles, ban others. An administrator can do nearly the same today. A backup is the help for that.
- **An administrator who doesn't want it** can kick the stand-in while the owner is away. Nobody gets the server by that.
- **Whoever runs the machine** can change the database, and so the owner. That is true today.
- **A program that the owner runs** and that sends messages through their app looks like the owner. It makes the wait longer, never shorter.
- **A backup put back by hand,** without `restore.sh`, keeps its old count.

## What the code must do

1. One table for stand-ins, with one row for each server: owner, stand-in, how far it is, the days to wait and the hours counted. No time of a sign. One yes or no for each sign-in, whether its app ever said "I'm here". One for the way back, with the server, the old owner and the hours. Both go when the server or an account goes.
2. Every change of phase locks the server first, as all changes of a server do, then reads the row again.
3. Each of picking, saying yes, stepping in, taking back and giving away is a `Purpose` of its own for `two_factor::with_proof`, bound to the sign-in and the server. An answer for one counts for no other step and no other server. They share the limits that exist: 5 tries for the password, then one a minute, and the one for codes.
4. Every limit is checked before the password is, and a stand-in who is too early gets "not yet" before any password is checked.
5. The sign is in one function. A list names the requests that call it. It never looks at `last_used_at`.
6. Whatever changes `owner_id` goes through `servers::set_owner`, which ends the stand-in and knows the way back. Only the host's commands may go past it, and only by saying so.
7. Log entries for picking, yes, ending, stepping in, calling off, the change, and taking back. None says when the owner was last there, and only "The owner is back" shows when they came. In the [log](server-api.md) they can't be deleted by the new owner, as all others.
8. The new tables stay out of a [copy to look around in](look-around.md), and go along to a spare and with a move.
9. [Children's privacy](childrens-privacy.md) says what is kept, in the same pull request.

## How it is tested

1. A phone on the quiet connection, an open `/live` connection and every `GET` request leave the count as it is. Each sign in the table sets it to zero, for each server that the person owns and for no other person.
2. The clock of the machine jumps a year forward and back. The count doesn't change. Restarts every 50 minutes count nothing.
3. A backup, a planned takeover and an unplanned one, each while waiting, in the 14 days and in the 30 days. A backup from before the table existed can still be restored.
4. Stepping in an hour too early, as another member, as a stand-in who was replaced, without a second step, and with the proof for another server or another purpose. All are refused.
5. The stand-in leaves, is banned, deletes the account, turns off the second step, or is signed out everywhere, one hour before the end. None of them becomes the owner.
6. A sign and the change of owner at the same moment, many times. Either the owner stays and the 14 days are over, or the owner changed and can take it back.
7. In the 30 days: every address and command that removes a member, deletes the server or changes its owner is tried against the old owner, from a list that is taken from the code. Only the host's commands work.
8. Both accounts are deleted in the 30 days, in either order, and the new owner gives the server back.
9. An owner who can host: afterwards they still can, and the new owner can't.
10. The new owner asks for everything that the server has of the old one, at every address that takes an account or a conversation. The answers are the same as for an administrator before.
11. Before the 14 days begin, no answer and no log entry tells the stand-in or anyone else when the owner was last there.
12. In the app: the window is open but not in front, in front without being used, and used. Only the last one says "I'm here".
