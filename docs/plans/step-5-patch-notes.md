# Patch notes for 0.5.0

What [step 5](step-5-social.md) adds, in the words that people will read in the app. Each pull
request adds its lines here. They move to `app/CHANGELOG.md` once 0.4.0 is tagged.

- Share your screen from Android, from the page of a call. From Android 15 on, you can share a
  single app instead. Android asks you each time, and "Stop sharing" is in the notification. The
  share ends when the screen turns off. The sound of other apps is not shared yet.
- Blocking someone now covers private messages as well as whispers and pokes.
- Say how you are doing: choose Online, Away or Do not disturb in the menu behind your picture, and
  write a few words with an emoji. The words can go away by themselves. People who share a server
  with you see it in the list of people and in your profile.
- Do not disturb in that menu silences Null9 on all of your devices, and others can see that you
  don't want to be disturbed.
- If you like, Null9 shows you as away after 10 minutes in which you use none of your devices. This
  is off until you turn it on in the settings, under Status.
- Send a voice message in a text channel. Press the microphone in the message box and talk, for up
  to 10 minutes. You can listen to it before you send it, or throw it away. Whoever runs the
  server can listen to voice messages in channels, and calls stay private.
- Play voice messages from others, jump to any place in them, and play them 1.5 or 2 times as fast.
- Servers can have emoji of their own, still or moving. Use them in messages and as reactions:
  press the new emoji button beside Send, or type a colon and the first two letters of a
  name.
- Add, rename and remove a server's emoji in Server settings, under Emoji and GIFs. The owner decides
  with a permission who else may do that. The person who runs the server has to update it
  first.
- Find a game that all of you have: "Games in common" above the channels compares your games with those
  of the people in your call, or of anyone you pick. It also shows games that only one of you lacks.
- Choose which games you share in "My games". Null9 finds what Steam and Epic Games installed on your
  computer, and you can add others by name. Nothing is shared until you say so, and only people who
  share theirs can compare. The person who runs the server has to update it first.
- Connect Steam with a key of your own to find every game on your account. The key stays on your
  device, and is sent only to Steam. Games that several people can play then say so, and come first.
- The settings page "Activity" is now called "Games".
- Servers can keep GIFs that everyone there can send: press GIFs in the
  window of the emoji button. Private messages can have GIFs of every server you are on. Whoever
  may manage emoji adds, renames and removes them in Server settings, under Emoji and GIFs. Moderators can now do that too. The person who runs the server has to
  update it first.
- Moving pictures in messages have a button that holds them still. They also wait while you are in
  another app, and stay still if you turned off moving pictures or your system asks for less motion.
- Pin what others should find again, from the menu of a message. "Kept here", the pin at
  the top of a channel, lists everything that is pinned there and leads to each message.
- Make a poll with the plus in the message box. It has 2 to 10 answers and runs for an hour to
  14 days. Everyone who can read the channel can vote, and see who chose what. You can end
  your own poll early.
- Links show the title, a few words and a picture of their page. The device of whoever sends the link
  looks at the page, so people who only read it contact nobody. Take a preview away with its cross, or turn them all off
  in the settings under Look.
- If you run a server, you can turn previews of links off for everyone in the server's settings. The person who runs the
  server has to update it first.
- Private messages with one person or a group of up to 10. Start one from someone's profile,
  their menu, or the plus beside "Direct messages".
- You choose who may write to you, under "Direct messages" in the settings. At first, messages
  of someone new wait as a request until you accept them.
- "Block" in the menu of a person stops their private messages, whispers and pokes. They are
  not told.
- Record voice messages in private conversations too. There only the people in the conversation can
  listen to them.
- See all files of a private conversation in its details.
- Notifications about private messages say who wrote, and never what.
- Only the devices of the people in a private message can read it. Whoever runs the server can
  see who writes to whom and when, but not what. Your messages are kept sealed on your device,
  and signing out deletes them there.
- A new device of yours can read private messages once you compare a code on it and on one that
  you already use. If someone's device was let in by nobody, Null9 asks you before it sends.
- Take your older private messages along to a new device. After you let it in, Null9 asks whether to
  copy them. They go over sealed, so the server can't read them.
- Keep a locked backup of your private messages on the server. Only your backup code opens it, and
  it brings your messages back if you lose all your devices. It is off until you turn it on in the
  settings, under "Direct messages". Nobody can replace a lost code.
- Turn on your camera in a call. You see your own picture first, and nobody else does until you say
  so. It is off in every new call, and Null9 says "Others see you" everywhere while it is on, also
  in the menu of its tray icon.
- Make a camera large with a click, hide one or all of them, and choose in the settings how good
  your own picture is. On a phone, cameras wait on mobile data until you ask for them.
- Cameras are encrypted like voices: the server passes them on and can't see them. Roles decide who
  may use one, moderators can stop a camera, and a server can set how many may be on at once.
- Ask for films and series for the group's Plex server. If whoever runs your server connected Seerr,
  open Requests on Plex above the channels, sign in with Plex, and search. You see what is there already and
  how far your requests are. Null9 asks you first whether you trust that Seerr, because it gets access
  to your Plex account.
- If you run a server, enter the address of your Seerr in the server's settings.
- Keep a list of friends, above your private messages. Ask someone who shares a server with you, in
  their menu, their profile, or with "Add a friend". The list shows who is online and what they
  play, and friends can write to each other without asking first.
- Private messages between two people can go straight between your devices, without the server. Null9
  asks you first, because the other person can then see your internet address. You can change it
  under "Direct messages" in the settings. If someone is away, the server keeps the message, sealed,
  until they are back.
- Files in private messages stay on your device. The server deletes them once everyone has them, or after 30 days. Files
  over 25 MB come only when you save them, and Null9 says until when you can.
- Report a message, a file or a person: right-click it, or hold it on a phone. You choose what is
  wrong, and the window says who will read it. Moderators don't see who sent a report. Reports
  about harm to a child, about intimate images or about the server's owner go only to whoever runs
  the server. Under Settings, "Reports you sent" on the page "Account" says how far they are.
- Report private messages too: you choose which of them go out, and nothing else does. Whoever
  reads the report will know that it was you, and the window says so.
- People with the new permission "Handle reports" get a page for them. From there they can hide the
  message, time out, remove or ban the person, and write down how it ended.
- The tools for moderators and admins are in the list on the left, in a part called "Moderation":
  reports, people, invites and the log. You see those that you may use.
  Press the heading to open the part. It shows how many new reports there are.
- Put groups of channels inside other groups, one level deep. Right click or hold a group's heading
  and choose "Make a group in", or drag a group below another heading. The person who runs the
  server has to update it first.
- Slow a busy text channel down: choose in the channel's settings how long each person waits between
  two messages, from 5 seconds to 6 hours. This takes the permission to delete messages, and people
  who have it are not slowed. While you wait, you can go on typing, and the button to send counts
  down. The person who runs the server has to update it first.
- Decide who comes in with an invite. In Server settings, under Welcome, a server can have rules that new
  people accept first, let a moderator decide about each of them, and let them wait before they write or join calls.
  All three are off until you turn them on. The person who runs the server has to update it first.
- Who asks to join is under "Manage people" in the part "Moderation", with their answer to your question. People with
  the new permission "Let new people in" decide, and can make invites that skip the waiting.
- While you wait to be let in, the server has its tab already, and Null9 tells you when it happens. The rules can be
  read again in the menu of the server.
