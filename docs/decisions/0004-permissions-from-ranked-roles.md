# 0004: Build permissions from ranked roles, groups and exceptions

**Status:** Accepted by the project owner, 2026-12-25

## Context

The project owner asked for a robust permission system. The first server version had
ranked roles, and overrides for a role in one channel. Permissions for many channels had
to be set one by one, and giving one person access took a role made just for them. How
permissions are stored, and the order in which they apply, is hard to change once servers
rely on it.

## Options

| Option | Gains | Costs |
| --- | --- | --- |
| Ranked roles that allow, with allow and deny in channels | Familiar from Discord, already built and reviewed | Less fine-grained than TeamSpeak |
| Number-based powers, as in TeamSpeak | Very fine control | Its own users find it confusing, and mistakes are easy to miss |
| A general rules engine | Any rule is possible | Hard to show on a settings screen, and one more dependency |

For groups of channels:

| Option | Gains | Costs |
| --- | --- | --- |
| A channel follows its group or has its own overrides | One place to look for who can get in | A channel with its own overrides misses later changes to the group |
| Channel overrides on top of group overrides | Group changes always arrive | Hard to see who can enter a private channel |

## Decision

Keep ranked roles. Add overrides for a whole group and for one person. A channel follows
its group or has its own overrides, never both. The order is: roles, the override for
everyone, the overrides for the person's roles, then the override for the person.

[The server interface](../server-api.md#permissions-in-a-channel-or-group) has the rules.

## What follows

- A following channel stores nothing of its own, so it cannot drift from its group.
- Moving a channel, or deleting its group, copies the group's overrides first. Neither
  can open a private channel.
- Whoever makes a change must outrank every role and person whose override it alters, and
  hold every permission that differs. This includes changes made by following a group.
- Following a group needs `manage_channels` in that group and `manage_roles` in the channel,
  but not `manage_roles` in the group. A refusal or trial run can therefore show one of
  the group's overrides to someone who manages channels there. The security review
  accepted this, because they gain no permission by it.
- Someone without a ranked role ranks equal to everyone else without one. If they are given
  `manage_roles` in one channel, they still cannot make exceptions there. The settings
  screen has to say so.
- What a person was denied is tied to their account, so leaving and coming back does not
  lift it.
- Channels that were in a group and had no overrides now follow it. This changed nobody's
  access, because groups had no overrides yet.

## Sources

- [Discord: permissions](https://docs.discord.com/developers/topics/permissions)
- [TeamSpeak users on its permissions](https://community.teamspeak.com/t/why-are-permissions-so-unnecessary-confusing-how-does-the-system-work/63916)
