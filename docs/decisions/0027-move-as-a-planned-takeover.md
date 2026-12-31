# 0027: Move a server as a planned takeover, in a file for one machine

**Status:** Proposed, 2026-12-31. The project owner approved the feature. This is how we suggest to build it.

## Context

A host wants to move a server to another machine, with everything on it. Two things are hard. The old server must not come back and run beside the new one. And the file with everything in it lies around afterwards.

## Decision

- **A move is a [planned takeover](0022-spare-server-with-one-in-charge.md)** that travels in a file. The old server signs the record that puts the new machine in charge, and keeps it. That record shuts its own door. So there is one rule for who is in charge, for spares and for moving.
- **The file is locked with age for a key that the new machine made** for this move alone. That key is deleted once the new server has opened.
- **Each machine asks for the check that the other one shows,** and compares it itself.
- **Only commands on the machines** can do any of it.

[Moving a server](../move-server.md) has the design.

## Other ways we looked at

- **A password or code for the file.** Someone has to send it and could lose it, and the file can be opened with it forever.
- **A normal backup, restored on the new machine.** That works today. But everyone has to sign in again, messages that wait for someone are lost, and nothing keeps the old server off.
- **A mark of its own on the old machine.** Then two things say who is in charge, and an app couldn't carry it.
- **The two machines talk to each other.** That is what a spare server does. It needs both at once and a private network between them.

## What follows

- It can be built only after [taking over with a spare](https://github.com/Sinoffate/null9/issues/745).
- We bring a version of age ourselves, because its newer keys need one that many systems don't have yet.
- Every new secret has to be sorted into one list: may it be copied or not?
- Every server gets the folder for the record, also one without spares, and refuses to start if a record lies there that it can't read.
