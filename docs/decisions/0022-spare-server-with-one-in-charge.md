# 0022: Follow with spare servers, and keep one in charge

**Status:** Proposed, 2026-12-30.

## Context

The group should be talking again within minutes after its server breaks. The project owner wants copies on other machines that stay in step. A
Null9 server decides who may be in a call and in which order things happened, so two that both decide are dangerous.

## Options

| Option | Gains | Costs |
| --- | --- | --- |
| **One in charge, others follow. A person switches** | Simple rules. The database can do it by itself | Someone has to press a button. The last seconds can be lost |
| The same, and a third machine lets them switch alone | Nobody has to be awake | A third machine, and more that can go wrong. Later, with a trial |
| All take changes at once | No switching | They can disagree on who was removed. Ruled out |
| Two machines that switch alone | No third machine | Neither can tell a dead machine from a cut line. Ruled out |
| Backups more often | Nothing new | Hours lost, and moving by hand |

## Decision

- PostgreSQL streams to one or more spares, through a tunnel with certificates on both sides. The tunnel reaches only the role for copying, never the socket that the Null9 server uses.
- A spare is added and removed only on the machines, never through the Null9 server.
- Each takeover has a higher number and a record signed with a key that all of the group's machines hold. Machines and apps stop using whoever has a lower one. For the same number, the machine that was numbered first wins.
- The button for taking over works for an hour after the copy stopped. Later it takes the command on the machine, because old copies hold old rights.
- Apps only go to addresses that they learned from the main before.
- Removals are confirmed one by one, so nobody relies on a ban that isn't copied. The main never stops because a spare is missing.
- Of the secrets, a spare gets only those that people's sign-ins and links depend on.

[A spare server](../spare-server.md) has the design.

## What follows

- Every spare is as sensitive as the main, and members can see how many there are.
- `spare-key` can't be replaced quietly: apps learn its public half from the main. Replacing it works only while they can reach the main.
- The rule that the app fills in the name for [security keys](0013-security-keys-at-sign-in.md) from the address gets one exception, for spares in its list.
- A machine that was replaced without a planned change copies everything anew. `pg_rewind` would need wider access.
- Whatever the server numbers so that apps can ask for what is new has to jump at a takeover. Whoever adds such a number adds it there.
- Anything new that takes a right away from someone has to join the list of changes that are confirmed.
- A new main version of PostgreSQL has to be installed on all machines together, with a new copy.
