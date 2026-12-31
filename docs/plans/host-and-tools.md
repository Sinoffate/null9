# Looking after a server, and tools for a group

Ten features that the project owner picked on 30 December 2026. They follow the [first plan](chat-and-hosting.md) for chat and
hosting, and its rules hold here too. The owner approved this plan the same day. **Only the
[nightly backups](../self-hosting.md#back-up-every-night) are built,** and the server warns about them. The app doesn't show that yet. The order among everything else is on
[a page of its own](https://github.com/Sinoffate/null9/pull/562).

| Group | Feature | Size | Needs first |
| --- | --- | --- | --- |
| **Every day** | [Your own names for people](#your-own-names-for-people), [#639](https://github.com/Sinoffate/null9/issues/639) | Small | Nothing |
| | [Works with a screen reader](#works-with-a-screen-reader), [#640](https://github.com/Sinoffate/null9/issues/640) | Medium, then a rule for good | Nothing |
| **A safe home** | [Restart notice](#restart-notice), [#641](https://github.com/Sinoffate/null9/issues/641) | Small | Nothing |
| | [Backups that test themselves](#backups-that-test-themselves), [#642](https://github.com/Sinoffate/null9/issues/642) | Medium | Nothing. Its warnings use [health of the host's machine](https://github.com/Sinoffate/null9/issues/617) |
| | [Sign in with your own login system](#sign-in-with-your-own-login-system) | Medium to large | A security design |
| **Work together** | [Diagrams and formulas](#diagrams-and-formulas), [#643](https://github.com/Sinoffate/null9/issues/643) | Medium | A check of the libraries |
| | [News in a channel](#news-in-a-channel) | Small to medium | [The choice of how to fetch pages](https://github.com/Sinoffate/null9/issues/471) |
| | [Ask your own AI](#ask-your-own-ai) | Medium | A security design |
| | [Look at a pull request together](#look-at-a-pull-request-together) | Large | The way that [a shared terminal](https://github.com/Sinoffate/null9/issues/618) sends text into a call |
| **One evening** | [Host an evening from your computer](#host-an-evening-from-your-computer) | Very large | [Guest pass](chat-and-hosting.md#guest-pass), a security design and a trial |

## Your own names for people

- **What it does:** "Name and note" on a person. Your name for them stands wherever theirs would, and the note shows in their profile.
- **Only you see it.** It stays on the device, because [our rule](https://github.com/Sinoffate/null9/pull/556) keeps from the host what someone thinks of others. Taking it
  along to your other devices can follow, sealed, once private messages have a safe way between them.
- **The real name is never far.** Pointing at your name shows it. Comparing codes, moderation, the log and private message requests show the real name first, so that nobody can be mistaken for someone else.
- **Mentions** are found by either name, and send the real one.
- **[Streamer mode](../security-model.md#streamer-mode)** hides your names and notes.

## Works with a screen reader

- **What it does:** every page and every button in a call reads out sensibly, and works without a mouse, in the normal interface. The other interfaces keep a way back
  to the normal one that a screen reader finds.
- **What gets announced by itself:** joining, leaving, muting, a call that ends, and new messages in the open channel. Who is talking is not, because it would never stop.
- **Checked by a test:** Flutter has [checks](https://docs.flutter.dev/ui/accessibility/accessibility-testing) for labels, contrast and the size of buttons, and we use them in places already. Every page then
  goes through them, and a new page without them fails.
- **Tests can't hear whether it makes sense.** So someone tries it with Narrator or NVDA on Windows, Orca on Linux and TalkBack on Android. We look for a person who uses one daily.

## Restart notice

- **What it does:** the host says "Restart in 10 minutes" with a reason, in the app or by a command. Everyone connected sees a countdown, and people in a call hear one quiet sound at a minute before.
- **Afterwards** the apps connect again by themselves and offer "Join the call again". No microphone opens before that press.
- **[Updating from the app](../decisions/0012-server-updates-from-the-app.md)** asks how long to wait and uses the same notice.
- **It only tells.** The restart itself stays with the update button or the host.
- **Who may:** accounts that can host. It covers every server on the machine.

## Backups that test themselves

- **First, backups by themselves.** Today the host makes them by hand, and an update makes one of the database. A new part makes one each night, of the database and the files,
  and keeps as many as the host sets. The start value is 7 days and 4 weeks. Files that didn't change take no extra space.
- **Then the test.** Once a week it restores the newest backup into an empty database of its own, starts the Null9 server's own check on it, and compares counts of accounts, messages and files. Then it throws
  that database away.
- **The host hears about it** when a backup or a test fails, or none was made for 3 days. The page for the host shows the last good one.
- **It is a small program next to the server,** off at first, without network and without control over Docker.
- **What stays out:** the same tables as in a [backup by hand](../self-hosting.md#back-up-and-restore), so the keys of calls, and those of private messages once they exist. The test doesn't count them as missing.
- **Deleted things stay in old backups,** for up to 4 weeks with the start value. The page for the host and the [security model](../security-model.md) say so.
- **Who can read them:** only the host's account on the machine, in the second folder too.
- **Copies elsewhere:** a backup on the same disk doesn't survive that disk. The host can name a second folder, such as another disk or a network drive. The app says so until there is one.
- **The key for two-factor sign-in** [stays out](../self-hosting.md#back-up-and-restore) of backups, as today, and the page reminds the host of it.
- **Not the same as a [spare server](chat-and-hosting.md#a-spare-server).** A copy that follows along also copies a mistake. A backup doesn't.

## Sign in with your own login system

- **What it does:** a host with a login for all services, such as Authentik, Keycloak or Authelia, adds "Sign in with ..." to Null9. It speaks OpenID Connect, the standard that these share.
- **How it goes:** the app opens the system's browser, and the person signs in there. Null9 never sees that password.
- **An account is tied to the login's own fixed id,** never to a name or email address, which could be given to someone else later. Someone who has an account already ties it once, while signed in.
- **New people** still need an invite, unless the host allows everyone who can sign in there.
- **Someone removed there** is out of Null9 within an hour, or at once if the login system tells it.
  With Authelia it can take [a day](../own-login.md#authelia).
- **Serious steps,** such as updating the server or deleting an account, ask for a fresh sign-in there.
- **One host account keeps its Null9 password,** so that a broken login system doesn't lock out everyone.
- **Private messages and call codes don't depend on it.** Whoever runs the login system can sign in as someone, as a host can today. The others then see a new device.
- **Library:** [openidconnect](https://crates.io/crates/openidconnect) for Rust, MIT, last release in December 2026.
- **Left out:** roles taken from the login system. They can follow.

## Diagrams and formulas

- **What it does:** text between marks, as in GitHub, becomes a picture: a flow chart or a sequence in the Mermaid language, or a formula in TeX. Pressing it shows it large, and the text can be copied.
- **Drawn on each reader's device,** without a web page inside the app and without asking anyone.
- **An older app** shows the text as a block of code. So does a text with a mistake, with a line on what is wrong.
- **A message is written by someone else,** so drawing has limits on size and time, runs beside the app's main work, and allows no links, scripts or pictures in a diagram.
- **Which library is open.** For Mermaid, [mermaid-rs-renderer](https://crates.io/crates/mermaid-rs-renderer) had a release in July 2026 and is young. For formulas,
  [flutter_math_fork](https://pub.dev/packages/flutter_math_fork) had none since May 2025. We take nothing that nobody looks after, so the first step is to check both, and leave formulas out if need be.

## News in a channel

- **What it does:** a channel follows the feed of a blog, website or release page. New entries come as a message with title, first lines and link.
- **Feeds only,** in the formats RSS and Atom. GitHub's release pages have one. Pages without a feed can't be followed, and the app says so.
- **The Null9 server fetches,** so the website sees the server's address, and no reader's. That is new: today the server contacts nobody by itself. So the host has to turn it on once for the machine, and the
  [security model](../security-model.md#what-the-app-contacts) says so.
- **It can't be led into the home network.** It uses the same guarded way of fetching as [link previews](https://github.com/Sinoffate/null9/issues/471).
- **Who may** add one: a new permission. At most 10 for each channel, asked every 30 minutes, and no more than 5 messages at once.
- **A feed is a stranger's text.** It shows as plain text, mentions nobody, and has a size limit. The reader for it loads nothing from outside and doesn't expand entities.
- **No pictures** from the page, because each reader's device or the server would have to fetch them.

## Ask your own AI

- **What it does:** someone writes `@ai` and a question in a channel where it is allowed. A model on a machine of the host answers in a thread.
- **Off three times over:** the host connects a model, someone who manages the server allows it in a channel, and a person asks. The channel shows a sign to everyone.
- **What it gets to read:** the question and the thread it stands in. Nothing else, and never by itself. Others who write in such a thread see the sign there too.
- **Never** in private messages, and never in calls.
- **What it can do:** answer in text, with the word "AI" at its name. It can't mention anyone, press anything, follow links or see who is there. So a trick hidden in a message can make it say something silly, and no more.
- **Which models:** anything with the interface that [Ollama](https://docs.ollama.com/api/openai-compatibility) and others share. The host writes its address in a file on the machine, and only addresses in a private network are taken.
- **The host could still pass it on.** Ollama itself also offers models that run at a company. Null9 can't see that, so the page for the host says it, and members read that the host decides where questions go.
- **One question at a time,** with a queue, and a limit for each person. The server keeps no questions besides the messages.
- **Left out:** summaries of a channel, pictures, and actions.

## Look at a pull request together

- **What it does:** someone in a call opens a pull request from GitHub. Everyone sees the changes side by side, and follows whoever leads: the file, the place and the line they point at. Anyone can look around alone
  and come back.
- **Each person's own app gets the changes from GitHub.** The call carries only what is open and where someone points, sealed like the call. So the Null9 server learns nothing, and nobody sees code that they may not see on GitHub.
- **What arrives through the call comes from someone else's app.** So it holds only owner, repository, number, version, file and line, each in a fixed form, and never a web address. Each app builds the address itself,
  and sends the person's key only to GitHub's own, also when an answer points elsewhere.
- **Public code needs no sign-in,** for up to [60 requests an hour](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api). For private code or more, a person adds a key of their own that can only read. It stays in the key store of the device.
- **GitHub sees** each person's internet address. The app asks before the first time.
- **Everyone looks at the same version.** If a new one comes in, the app says so and doesn't jump.
- **Comments** open GitHub in the browser at first. Writing them in Null9 can follow.
- **Left out:** GitLab and others, and editing.

## Host an evening from your computer

- **What it does:** "Host an evening" starts a small Null9 server inside the app on Windows or Linux. Friends join with an invite. When it ends, everything on it is deleted.
- **What it is:** the same Null9 server, media server and database as always, as programs of their own that the app starts and stops. Everyone on it is a [guest](chat-and-hosting.md#guest-pass), and the one who hosts runs it.
- **How friends reach it is the hard part:**
  - The app asks the router to open the ports for the evening, if it can and the person agrees. Many routers have that turned off.
  - Some internet lines share one address among many homes. Then it can't work without help from outside, and we have no company in the middle. The app tests this first and says so honestly.
  - In the same house, or over Tailscale, it always works.
- **No domain and no certificate from outside.** The invite holds the fingerprint of the server, and the app trusts only that one.
- **Friends learn the host's home address,** and the host learns theirs. The app says so before.
- **What it costs:** a much larger download, so these programs come separately, signed like an update. The computer has to stay on, and its upload carries everyone.
- **Windows may warn** about new programs that open ports, as it [does already](https://github.com/Sinoffate/null9/issues/570) with others of ours.
- **First a trial** ([#644](https://github.com/Sinoffate/null9/issues/644)): all three programs on a Windows PC, and how many of the group's homes can be reached. If it is fewer than half, we would rather not build it.

## What needs an answer first

`security-engineer` wrote a security design for [own login](../own-login.md), [the AI](../own-ai.md) and
[hosting an evening](../host-an-evening.md) ([#645](https://github.com/Sinoffate/null9/issues/645)). Where they say
something else than this page, they count. The same role checks the feeds with the choice for link previews.

**Nothing was tried yet.** Facts about other products come from the pages linked here, read on 30 December 2026.
