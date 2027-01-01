# 0030: Let a picked member step in, slowly and with a way back

**Status:** Accepted, 2027-01-01. The project owner approved the feature and its rules. It is built. The app shows it behind the switch for what comes after 0.5.0.

## Context

If the owner of a server is gone for months, nobody can take their place. Giving a server to someone else can't be undone by the one who lost it. And the server has to decide this while the person it concerns isn't there to answer.

## Decision

- **The owner picks the person beforehand,** and nobody else ever can. The stand-in needs a second step at sign-in.
- **Only a person using Null9 counts as being there:** signing in, writing, joining a call, or the app saying that it is being used. A device that only waits for messages doesn't count.
- **The server counts the hours it ran,** without looking at a clock. After a restored backup, a move or a takeover by a spare, it starts anew.
- **The change can be taken back for 30 days.** The server itself refuses whatever would spoil that.
- **Only the field "owner" changes.** No account, key, message or right to host moves with it.

[Stepping in for an owner who is away](../stepping-in.md) has the design.

## Other ways we looked at

- **The time of the last request, which the server keeps already.** A phone in a drawer moves it every hour, so nobody could ever step in.
- **Counting by the date.** One wrong clock, or a backup from last year, and the time is over at once.
- **Administrators vote for a new owner.** Then a few people together can take a server from someone who is on holiday.
- **A sealed code that the owner gives to someone.** It works at once and for whoever finds it, and the owner gets no warning.
- **Only a command for the host.** It comes too, for when nobody was picked. But often the owner is the host.

## What follows

- Giving a server away has to ask for the password and the second step as well. Otherwise a stolen sign-in would be enough, and that would be the easier way. It does since [#1002](https://github.com/Sinoffate/null9/issues/1002).
- On a machine that isn't always on, the wait takes longer than its number says.
- Apps get a new message, "I'm here". An older app doesn't send it.
- Every new way to remove a member, delete a server or change its owner has to respect the 30 days.
