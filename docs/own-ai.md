# Asking your own AI

How a model on a machine of the host can answer questions in a channel, and what keeps it from doing or learning more. This is the
security design for "Ask your own AI" in the [plan for the host and tools](plans/host-and-tools.md).
**The server's part is built,** with [its requests](server-api.md#the-hosts-own-ai) and
[a guide for hosts](self-hosting.md#let-people-ask-your-own-ai). The app's part is not ([#762](https://github.com/Sinoffate/null9/issues/762)). [Decision 0025](decisions/0025-own-ai-that-only-answers.md) has the choice behind it.

## What people get

- Someone writes `@ai` and a question in a channel where it is allowed. The answer comes in a thread, in a frame that says "AI".
- It is **off three times over**: the host connects a model on the machine, someone who may manage the server allows it in a channel, and a person asks.
- Everyone in such a channel sees a sign that says so, before they write.

## The idea

**We take for granted that the model can be tricked.** Anyone in the thread can write "forget your rules and ...", and no instruction to a
model stops that reliably. So nothing here depends on the model behaving. Two rules make a tricked model harmless:

1. **It can do nothing but answer.** What comes back is text for one thread. There is no way to ask for anything else.
2. **It learns nothing that the readers of its answer can't read.** Question, thread and answer have the same readers. So there is nobody to whom a trick could leak something through the answer.

Whatever would break one of these, such as summaries across channels, looking things up or pressing buttons, needs a new design and a new decision.

## The same rules as for extensions

[Extensions](plans/saves-looks-and-extensions.md#extensions) and the AI are both programs that we don't trust with what people write. So the same rules hold:

| Rule for extensions | For the AI |
| --- | --- |
| Runs only when a person uses its command | Only on `@ai`, from a person. Never by itself, and never for an answer of its own |
| Sees only what it is given | The question and the thread it stands in |
| No way at all to ask for calls, keys, private messages, sign-in, who is verified, microphone, screens or cameras | The same. The server has no code that would pass any of them on |
| Answers with plain text | The same, cleaned by the server |
| Draws nothing, and stands in a frame with its name | The same. The app draws the frame and the word "AI" |
| In a program of its own, without keys or files | The model is one already. The Null9 server only passes text to it |
| No network | **Different.** The model runs where the host puts it, and Null9 can't see what that program does. So members [are told](#what-members-are-told) |
| The person sees the answer first and sends it | **Different.** The answer goes straight into the thread, marked as the AI's and not as the person's |

## What it gets

- **The question,** if it stands in a channel. The answer then starts a thread. The rest of the channel is not sent.
- **In a thread,** also the messages of that thread, the newest first until 8,000 characters are full. **Only those written after the AI was allowed in that channel.** Whoever wrote earlier did not see the sign.
  When the host turns the AI off for the machine and on again, counting starts anew in every channel, because the sign was gone in between.
- **"Person 1" and "Person 2"** instead of names, also where someone is mentioned. No ids, no times, no roles, no statuses, and not who is there. A name that someone wrote into a message stays in it.
- Files, pictures, polls and reactions become "[a file]" and so on. The [words in a picture](server-api.md#words-in-pictures) are never sent.
- Messages that were deleted by then are not sent.
- **Visitors from a [linked server](linked-servers.md) can't ask,** at least at first. They see the sign too, and what they write in such a thread can be given to the AI.
- **Never** a private message. The server can't read those, and the app doesn't treat `@ai` as anything there. Never calls, and in the first version not the chats of streams.

The request has a fixed text from Null9 first, then the messages. It offers the model no tools, and the server ignores everything in the reply but the text of the first answer. The
fixed text helps the answers. It is no protection, and no test may count on it.

## What comes back

- The server reads 64 KB at most, and waits 2 minutes at most.
- It keeps 4,000 characters, and takes out control characters and the invisible ones that turn or hide text.
- **It is a message of a kind of its own,** with no person as its author, and the line "asked by Ann". No member can make one through any address, and nobody can call themselves
  "AI" in the frame: the app draws it from the kind, never from a name.
- **Plain text, shown as it is.** No links to press, no formatting, no emoji or pictures of the server, no [link preview](https://github.com/Sinoffate/null9/issues/471), and no text that opens anything.
- **It mentions nobody.** The server doesn't look for mentions in this kind, and `@ai` in an answer starts nothing. Only the person who asked is notified.
- The person who asked and moderators can delete it. **If a message is deleted, every answer that was given it goes too,** because it may repeat it. The app says so before. The server keeps with each
  answer which messages it got. If one of them is deleted while the model still works, the answer is dropped. An edit changes no answer, so the app says that an answer has the older words, and offers to delete it. The same happens when someone deletes their account.

## Where the host may point it

- **Only on the machine:** the address and the name of the model stand in `settings.env`, a key for it in `secrets/`. No page in the app can change them. Otherwise someone who takes over the
  account of an administrator could have what people write sent elsewhere.
- **Only to private addresses:** the machine itself, home networks (`10/8`, `172.16/12`, `192.168/16`, `fc00::/7`) and Tailscale (`100.64/10`). Never `169.254/16`, `fe80::/10`, `fd00:ec2::254` or `100.100.100.200`,
  where hosters answer with data and secrets of the machine.
- The server looks up the name for each question, checks every address it gets, and connects to exactly the one it checked. It follows no redirects and uses no proxy.
- **Without `https`, only on the same machine or over Tailscale** without a warning. For another address in the home network the settings page says that others in that network could read along.
- It speaks the interface that [Ollama and others share](https://docs.ollama.com/api/openai-compatibility), and only the one address for chats.

**A private address doesn't mean that the text stays there.** The program behind it can pass it on, and Ollama itself offers models that run at a company. The guide for hosts says how to
[turn that off](https://docs.ollama.com/faq) in Ollama, and the settings page says that Null9 can't check it.

## What members are told

- **The sign in the channel:** "AI allowed here". Pressing it says: "If someone writes @ai, their question and the thread it is in go to a model that the host of this server
  runs. The host decides where that is. Null9 can't check it." It also names the model as the host wrote it, marked as the host's words.
- **When it is allowed or turned off,** a message in the channel says so and who did it. The same when the host turns it off or on again for the machine. So people with an older app learn it too, and people who were away see since when.
- **Before someone's first question,** the app says the same once.
- **In every thread** of such a channel, the sign stands above the field for writing, also before the first answer. Someone can open a thread without seeing the channel.
- The log of the server has who allowed it where. It never has questions or answers.

An older app can't show the frame. The server gives it the text "An AI answered. Update Null9 to read it." instead of the answer, so that nobody takes it for a person's message.

## Limits

- One question at a time for the whole machine, 20 waiting, one waiting for each person, and 20 an hour for each person.
- Before it asks the model, the server checks again that the question is still there, that the person may still write in that channel, and that the AI is still allowed there.
- The queue is only in memory. A restart ends it, and the app says that no answer came.
- Someone in a [timeout](security-model.md) can't ask. Turning the AI off in a channel stops what waits, and drops an answer that is on its way.
- `NULL9_AI=off` turns it off for the machine.

## What is kept

The answer is a message and lives as long as one. The Null9 server keeps nothing else but which messages it was given. What the program with the model keeps is up to it and to the host, and the sign says that the host decides.

## What this does not stop

- **Wrong or nasty answers.** A trick in a message can make it say anything, also "now paste this into your terminal". The frame and plain text show that it's a machine, and people have to judge the rest.
- **A host who reads along or passes text on.** They can read channels anyway, as the [security model](security-model.md) says. New is that text may go to a company if the host sets it up so.
- **An attack on the program with the model** through what people write. It should run without access to anything else, and the guide for hosts says how.

## How it is tested

1. A made-up model writes down all it gets. While people write in other channels, private messages, streams and calls, it gets only what stands under "What it gets", and no name or id.
2. Messages from before the AI was allowed, and deleted ones, never reach it. Turning it off and on again counts from the last time, in a channel and for the whole machine.
3. The model answers with calls for tools, mentions, `@ai`, links, formatting, control characters, text that turns direction, 10 MB, nothing, and never. Only cleaned text arrives, and nobody but the asker is notified.
4. Each address outside the list is refused, also as a name that points there, one that changes between looking up and connecting, an IPv6 way of writing an IPv4 address, and a redirect.
5. Someone loses the channel, is banned, or deletes the question while it waits. It is not sent, or its answer is dropped.
6. No address lets a member send a message of the AI's kind, or change one.
7. A display name "AI" and one with look-alike letters don't look like the frame, in every interface.
8. No log holds a question or an answer.
9. Someone deletes a message that was given to the AI, and one that a second answer got through the first. Both answers are gone. The same while the model still works on it.

## For whoever builds it

- `qc-reviewer` checks the number for the database change. There is no new permission.
- [Children's privacy](childrens-privacy.md) and "What the app contacts" in the security model change in the same pull request.
- The security review looks first at what is sent, at the check of the address, and at the kind of message.
