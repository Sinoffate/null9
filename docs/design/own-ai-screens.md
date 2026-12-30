# Screens for asking your own AI

**Status:** Proposals for [#757](https://github.com/Sinoffate/null9/issues/757). The project owner agreed to [the
feature](../plans/host-and-tools.md#ask-your-own-ai) on 2026-12-30 and has not seen the screens yet. What the AI gets and may do is set in
[the security design](../own-ai.md), which counts over this page. The server's half is
[#761](https://github.com/Sinoffate/null9/issues/761), the app's [#762](https://github.com/Sinoffate/null9/issues/762).

The rules from [main screens](main-screens.md) hold here too. Names, addresses and answers in the pictures are examples.

## Where to find them

The places follow [the map of the app](https://github.com/Sinoffate/null9/pull/675).

| What | Where |
| --- | --- |
| Asking | `@ai` in a message. There is no button for it |
| The sign | "AI allowed here", beside the name of the channel. On Android, below it |
| The sign in a thread | "The AI can read this thread", above the field for writing |
| Allowing it | The settings of the channel, for people who may manage the server |
| The model | A part of "Health" in the settings of the server, for accounts that can host |

**Where it isn't allowed, there is no sign.** Only someone who types `@ai` there reads that nobody will answer. Without a model, or on an older server, there isn't even the switch.

## A question and its answer

![A question in a channel, and the answer in its thread](desktop-ai-thread.png)

- **The answer has a frame of its own:** a dashed line, a bar with a sign and "AI", and who asked. It has no picture and no name, so it doesn't look like a person.
- **"A program wrote this. It can be wrong."** stands below every answer, also below one with older words or a missing end.
- **In the channel,** the question shows "1 answer" like any thread.
- **The sign above the field** is there in every thread of a channel where the AI is allowed, also before the first answer. Someone who opens a thread directly, as from a
  notification, hasn't seen the sign in the channel. A press on it opens the same text as the sign in the channel.

![What the sign says](desktop-ai-sign.png)

- **The words of the sign** are those of the design. Below them, the host's own words for the model stand in quotes, so that they don't look like Null9's.

![Before someone's first question](desktop-ai-first.png)

- **It comes once for each person and server,** and again if the host changes the model or its address. It has the host's words for the model too.
  The question stays in the field until they press "Ask".
- "Back to my question" has the focus at first.

![Typing @, where it isn't allowed, a thread without an answer, waiting, answering, and every limit](desktop-ai-asking.png)

- **Waiting shows in the thread,** where the answer will be, for everyone. The number counts down, and a screen reader says only "The AI is answering" and the answer's arrival, and only to the person who asked.
- **A question over a limit isn't sent.** It stays in the field with the reason.
- **Where the AI isn't allowed,** a line says so while someone types `@ai`. The message can be sent as any other.
- **"Stop asking"** drops the question or its answer. The message itself stays.

![Older words, the menu, what it was given, no answer, a long answer, plain text, deleting, look-alikes, and older apps](desktop-ai-answers.png)

- **An answer with older words** says whose message changed and when. That it can be wrong stays below.
- **"What the AI was given"** counts the messages and marks them in the thread. Everyone who reads the answer can read all of them anyway.
- **"Ask again"** is only for the person who asked. It counts as a new question.
- **Deleting a message** says how many answers go with it, before it happens. The same question comes when the answers of several messages go, and it has one number.
- **Nothing in the frame can be pressed** but its menu. The text can be selected and copied.

![The sign, an answer, the first question and the page for the host on Android](android-ai.png)

## Allowing it in a channel

![The switch in the settings of a channel](desktop-ai-channel-settings.png)

- **It is off at first.** Turning it on shows what follows, before "Save": everyone reads a message about it, and older messages never count.

![Off, off again, the messages in the channel, no model, no permission, off and on for the machine, and turned off by the host](desktop-ai-channel-states.png)

- **The message in the channel** is an ordinary line of the server with the name of whoever did it. An older app shows its words.
- **When the host turns the AI off,** the switch is dimmed with the reason, and the sign goes away in every channel. Each channel where the AI was allowed says so.
- **When the host turns it on again,** the channels keep their choice, but counting starts anew: a message says that the AI is on again, and only what is written after it can be given to the model. The same
  holds when the model was taken out of the settings and comes back. A model that only doesn't answer for a while changes nothing, because the sign stays.

## The page for the host

![The part about the AI on "Health"](desktop-ai-health.png)

- **It only shows,** and changes nothing. The address, the model's name and the words for members are set on the machine, and the page says where.
- **"Ask a test question"** sends a fixed sentence and shows what came back. It never sends anything from a channel.
- **It counts questions** and never shows one, nor who asked.

![No model, no answer, a wrong name, no encryption, an address that isn't allowed, a wrong key, off, and a test](desktop-ai-health-states.png)

- **Each problem has its own words** and names what to do. The key is never shown.
- **An address on the internet** is refused, without a way around in the app.

## In the other interfaces

An answer goes through the same part as any message, but with a kind of its own. Each interface has to keep three things: the word "AI", the frame, and that no person's name or picture
stands where an author would. "AI allowed here" stands with the name of the channel in each of them, or the interface has to open the normal view for such a channel.

## Keyboard and screen readers

- The sign is a button after the name of the channel in the order of the Tab key. A screen reader says "AI allowed here, button, says what that means".
- An answer is read as "Answer of the AI, asked by Ann, 14:21", then its text, then that it can be wrong.
- `@ai` is in the list that opens with "@", so the arrow keys and Enter reach it.
- When an answer arrives, the focus doesn't move.
- On a phone, a sheet that opens during a call ends above mute, deafen and leave.
- The dashed line and the bar keep a contrast of 3 to 1 in every theme. The word "AI" is there for everyone who can't see them.

## What the app needs from the server

| What | For |
| --- | --- |
| Whether a model is set up and turned on, and the host's words for it | The switch and the sign |
| Whether the AI is allowed in a channel, who allowed it, and since when it counts | The sign |
| The place in the queue, and that a question is being answered, dropped or lost | Waiting |
| Which messages an answer was given, and which of them changed since | Older words, "What the AI was given", and the question before deleting |
| Whether the end was cut off | A long answer |
| For accounts that can host: address, model, the last time, the count for the day, and the last problem | "Health" |

## Beyond the design

What these screens add to the security design:

- "What the AI was given" is open to everyone who can read the answer. The server gives each reader only messages that they may read.
- The question before the first use comes again when the host changes the model or its address.
- "Stop asking" while a question waits or is answered.
- The test question for the host, which counts towards the one question at a time.
- A count of the questions of the day, without names.
