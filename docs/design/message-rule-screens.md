# Automatic rules for messages

**Status:** Proposals for [#519](https://github.com/Sinoffate/null9/issues/519), part of the
[moderation tools](../plans/moderation.md) that the project owner approved on 2026-12-30. The owner has not
seen these screens yet. What `security-engineer` still has to decide is [at the end](#what-security-has-to-decide).

The rules from [moderation screens](moderation-screens.md) hold here too. Names and words in the pictures are examples.

## Rules for these screens

- **Nothing happens in secret.** Whoever is stopped by a rule is told at once, and told when moderators can read
  what they wrote.
- **A rule never removes or bans anyone.** The most it does is a timeout of a day. Everything beyond that is for people to decide.
- **Every rule can be tried out first,** and starts turned off.
- **The page says what the rules can't do:** read private messages or hear calls. Nothing leaves the server.

## The list

![The four rules, with what each does](desktop-rules.png)

"Rules for messages" is in the settings of the server, under "Safety". Only people with a permission of its own can open it.
How long messages are kept on the whole server gets its place below the rules, when it is built.

| Rule | What can be set |
| --- | --- |
| Blocked words | Up to 1,000 words and phrases |
| Too many mentions | How many people in one message, 5 at first. `@everyone` and a role count as more than the limit |
| The same message again and again | How often, and in how many minutes, over all channels together. 3 times in 5 minutes at first |
| Links from new people | How long someone counts as new, 3 days at first |

## One rule

![Blocked words, with what the rule does](desktop-rules-words.png)

- **Off, "Try it out" or On.** The choice counts after "Save".
- **What it does** is at least one of three. Without one, "Save" waits and a line says why. "Hold the message back" is
  ticked at first, and "Time the person out" shows for how long once it is ticked: 1 minute to 1 day.
- **Where it doesn't count:** channels, groups of channels and roles. People who may delete messages in a channel are always left out there.
- **Words:** capitals and accents make no difference. Only whole words count, so that a harmless word with a blocked one inside it isn't held back. A star at the
  end finds longer words too. It needs 3 letters before it. There are no other patterns, because they could slow the server down.
- **A channel that the viewer can't see** and that is left out stays left out when they save. The page always says "Channels you can't see are not listed".
- **If someone else saved meanwhile,** the page says so and shows the newer state, as with roles.

## Trying it out

![What a rule would have caught](desktop-rules-trial.png)

- **Nothing is held back, and nobody is told.** The page lists what the rule would have caught in the last 7 days.
- **Only messages in channels that the viewer can see** are in the list and in its number.
- **No text is stored for this,** only which message it was. A message that is deleted leaves the list, and the list
  goes when the rule is turned on or off.
- **Changing the rule** empties the list, because it no longer fits.

## When a rule stops someone

![A message that was not sent, with the reason above the box](desktop-rules-held.png)

![What the person reads for each rule, a changed message, a timeout, the report, and a word that can't be used](desktop-rules-states.png)

- **The text stays in the box,** with the files. The line above it says which rule it was and what would help. For blocked words it names
  the word, because people would otherwise guess.
- **The line goes** as soon as the text changes.
- **Changing a message** is checked in the same way. If a rule stops the change, the message stays as it was.
- **Polls, names of threads and files, and forms** are checked too. What was written before the rule came stays.
- **"The moderators were told"** is in the line whenever they were. It is never left out.
- **After a timeout by a rule,** the box says until when and that it was a rule. It suggests asking a moderator if that was wrong.

## What the moderators see

- **Under "Reports",** with "Found by a rule" where a report from a person says when it came in. Nobody has to wonder who sent it.
- **The same person and rule stay one entry for an hour,** with how often and the newest 5 messages, so that a raid doesn't fill the list.
- **One notification** for each entry, not for each message.
- **Timeouts by a rule** are in the [history of a person](member-history-screens.md) and in the log, as "by the rule Blocked words".
- **The log** says who changed which rule. It never has the words of the list.

## On Android

![The list, one rule, trying it out, and a message that was not sent](android-rules.png)

## Keyboard and screen reader

- The three states are one stop, and the arrow keys move between them.
- The line "Not sent" is read at once. The focus stays in the message box, at the end of the text.
- In the list of words, an entry that can't be used is announced with its line number after "Save", and the focus goes there.
- "On", "Off" and "Trying it out" are words in the list, never only a color.

## In the other interfaces

The line "Not sent" comes through the same place as other refused messages. The page opens in the normal view.

## What it needs

| Needs | From the server |
| --- | --- |
| The rules, with what each does and where not | Only for people with the permission |
| A refused message | Which rule, the blocked word or the limit, when a link is possible, and whether moderators were told. For an older app, one sentence that says the same |
| What a rule would have caught | The messages that this viewer may see, in pages |
| An entry in the reports | Made by a rule, with how often |
| Whether the server knows the rules | Otherwise the page isn't there |

## What Security has to decide

1. A held back message is never stored, except when the rule tells the moderators. Then the report keeps a copy, as long as any report. Is that right?
2. May the line name the blocked word? It helps people who did nothing wrong, and it helps someone who is looking for a way around.
3. To find the same message again, the server remembers for a few minutes what each person sent. Should it hold only a fingerprint of it, in memory?
