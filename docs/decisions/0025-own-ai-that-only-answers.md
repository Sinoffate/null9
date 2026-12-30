# 0025: Let an AI only answer, where all of its readers already read

**Status:** Proposed, 2026-12-30.

## Context

Hosts want to ask a model on their own machine from a channel. Models follow instructions in the text they read, whoever wrote them, and nobody knows a sure way to stop
that. What people write is also what we promise to look after.

## Options

| Option | Gains | Costs |
| --- | --- | --- |
| **It gets one question and its thread, and gives back text** | A trick can only make it say something silly | It can't look things up or do anything |
| It reads the channels that the asker can read | Better answers, summaries | An answer in one channel can carry what stands in another |
| It may use tools, such as searching or moderating | Much more useful | Whoever writes a message could use them. Ruled out |
| A filter or a second model looks for tricks | Can be added to anything | Catches some of them. No basis for a promise |
| The app asks a model on the person's own machine | The host has no part in it | Others' messages would go wherever each person sends them, and nobody could be told |

## Decision

- The AI follows the rules for extensions. It runs when a person asks, sees only what it is given, and answers with plain text in a frame that the app draws.
- It gets the question and its thread, from the moment that it was allowed there, and without names.
- The answer goes only to people who can read all of what it was given.
- The host sets its address on the machine, and only a private one. Members are told that Null9 can't check where the text goes from there.

[Asking your own AI](../own-ai.md) has the design.

## What follows

- Summaries of channels, pictures and actions stay out. Each would break one of the two rules, and needs a new decision.
- Private messages and calls stay out for good. An AI there would be one more listener.
- Rules for extensions and for the AI change together.
