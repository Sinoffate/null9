# Patch notes for after 0.5.0

What is built for the releases after 0.5.0, in the words that people will read in the app. Each
pull request adds its lines here, under a heading for its group of features. `app/CHANGELOG.md`
takes them over with the release that they come out in. Until then, the app shows none of it
without the switch "Try what comes after 0.5.0", which
[only test versions have](step-5-social.md#keeping-it-out-of-040).

## Screenshots

- Take a screenshot with a key of your choice, also while a game is in front. Pick a part, draw
  on it, and send it to a channel or save it. Choose the key under Hotkeys, or use the
  plus beside a message.
- Cover what nobody should see. It is painted over, so nothing of it is in the picture you send.
- Mark up any picture before you send it, on Android too.
- Null9's own windows can be left out of your screenshots, on Windows and on most Linux desktops
  with X11.

## Every day

- Ctrl+K opens a box that finds any channel, stream or person on all your servers from a few letters.
  Arrow keys choose, and Enter goes there. On Android, the search button opens it.
  "Jump to a channel or person" on the search page opens it without the key.
- Choosing a person in it opens your private messages with them, or their profile if they can't be written to.
- Before you type, it lists where you were last and what is unread, private messages too.
- A voice channel first shows who is there and whether your microphone will be on. A second press
  joins.
- To search messages, choose the last line of the box or press the search button at the top.
- Add a time to a message, and everyone reads it in their own time zone, with "in 3 hours" beside it.
  Press the plus in the message box and then "Add a time", or type `/time 18:00`. Point at a time to see its
  full date, or press it on a phone. Nobody sees which time zone is yours.
- Hide a spoiler. Select text, press the plus in the message box and then "Hide as a spoiler", or type
  `||text||`. A picture has a switch for it before you send it. Others see a gray cover until they press it, also in
  the search and in threads, and notifications say "[Spoiler]". It is a courtesy and not a lock: an older app shows it.
  Titles of streams and answers of polls can't be hidden, and pictures only on a server with this version.
- **Message of the day.** Put an announcement above the messages of your server, with a last day if
  you like. Everyone sees it once, whichever device they put it away on, and never during a call. To
  read it again, right-click the name of the server at the top, or press the arrow beside it on a phone.
  Write it under "Welcome" in the server's settings.

## Calls

- **Type to talk.** Type a line in a call, and a computer's voice reads it out to everyone. It works
  while you are muted. Open it under "More" in the call panel, or set a key for it under Hotkeys. The
  voice is made on your device, and the text is not sent or kept. You can send from Windows and Linux.
- **Share your screen in AV1.** AV1 looks better than H.264 at the same bitrate. Under "Format" in
  the share window, choose it if your graphics card can make it: NVIDIA RTX 40, AMD RX 7000, Intel
  Arc, or newer. H.264 stays the usual choice. While someone watches from a phone, everyone gets
  H.264, and AV1 comes back by itself.
- **Share your screen in H.265.** It looks better than H.264 at the same bitrate, and more graphics
  cards can make it than AV1. Choose it under "Format" in the share window. People can watch it on
  Windows if their graphics card decodes it and they try what comes after 0.5.0, too. While someone
  watches who can't, such as on Linux or a phone, everyone gets H.264, and H.265 comes back by
  itself. Whoever runs your server has to update it first.
- **A sleep timer.** Under "More" in a call, you can let Null9 leave the call for you: after a while,
  at a time of the day, or once you have been quiet. Streams that you watch stop too. A minute before,
  Null9 asks without a sound, and one press on "Stay" keeps you there. It holds for one call. Your
  computer or phone stays on.
- **Blur what is behind you.** On Windows and Linux, the window "Your camera" has the choice "Behind
  you": your room as it is, blurred, or one plain color. It happens on your computer, before anything
  is sent. It is no promise of privacy. Parts of your room, people behind you and what you hold can
  still show clearly. The plain color hides the most. If your computer can't keep up, others see
  nothing instead of your room, and Null9 tells you.
- **Streams on your speakers, voices on your headset.** On Windows and Linux, "Voice and sound" in the
  settings lets you pick a speaker for streams and the soundboard, and another one for Null9's own sounds.
  Null9 takes the sound of both out of your microphone. Some Bluetooth speakers play too late for that, and
  the app then tells you.
- **Use calls with one hand.** On an Android phone, "Look" in the settings has "Arrange the app". Pick
  "Left thumb" or "Right thumb", and the buttons of a call gather in the lower corner on that side.
  Mute, deafen and leave stay in view on every page you open from the call, also while you type. It is
  off at first, and holds for this phone only. Tablets, a phone held sideways and the other interfaces
  keep the usual buttons.
- Mute, unmute or leave a call with the button on your headset, on Windows and Android. Choose in
  Null9 settings, under Voice and sound, what it does. There you can also try what your headset
  sends. It does nothing until you choose.
- **Your call comes along when you leave the Wi-Fi.** On Android, Windows and Linux, the call moves to
  mobile data or another network by itself, and back again at home. On a phone that takes about a
  second. On a computer, others can miss what you say for 3 to 4 seconds. "Changing networks" shows if it
  takes longer than a moment. If your server can only be reached at home, Null9 says so.
- **A phone call comes first.** When your Android phone rings during a call, Null9 mutes you, goes
  quiet, turns your camera off and covers your shared screen. Afterwards you hear the call again and
  stay muted until you press "Unmute". In Null9 settings, under Voice and sound, you can turn this
  off, or let Null9 unmute you afterwards. If your phone rings silently, this may start only once you
  answer.
- **Raise your hand.** "Raise hand" on the page of a call, under "More" or with a key of your own shows
  everyone who is next. After you have talked, Null9 asks whether to lower it. Someone who may mute
  people can lower any hand. The sound for it has its own volume, and can be turned off.
- **Be right back.** One press mutes you and shows others a cup, with how long you have been gone. It
  ends when you unmute or press your talk key. "I'm back" ends it and leaves you muted.
- **Knock on a channel.** Where you can't just join, because a temporary channel is full or because
  you may not, "Knock" on the page of the channel asks the people inside, with a few words if you like. Anyone of
  them can let you in for that one visit. You then get two minutes to join, with your microphone off.
  If nobody does, you don't learn who saw it.
- **Let people in.** Who knocks shows above the people in the call, in the panel of the call and in a
  notification that you can answer from there. The sound has its own volume, and can be turned off. For a channel that not
  everyone may join, someone who may change its permissions turns this on in the channel's settings. In
  streamer mode, knocks are held back unless you ask to be told of them without a name.
- **Say what is going on.** Anyone in a call who may speak can write one line, such as "Last round",
  below the title of the call's page. It stands below the channel's name for everyone who sees the
  channel, so they know before they join, and goes when the call ends. It is not encrypted, and
  whoever runs the server can read it.
- **Your voice channels on the home screen of an Android phone.** Add the Null9 widget and choose up to 4
  voice channels. You see who is there without opening the app, and a press joins the call. It is right
  within a minute while you use your phone, and says how old it is without a connection. It can show
  numbers in place of names, and needs "Notifications on this phone".
- **Control Null9 from scripts and button boxes.** On a computer, turn on "Programs on this computer" under "Control pad"
  in the settings, and give each program a key. It can then mute you, join a channel, play a sound or put up
  the pause card, and you choose what each one may do. It does not protect you from a bad program.
- **Show the others a terminal.** On Windows and Linux, the share window has a tab "Terminal", and there is
  the command `/terminal`. The others read it as text that stays sharp and that they can copy, also on
  Android, but nobody else can type in it. Only you see it at first. Null9 asks before the call sees
  anything, and you can pause it at any time.
- **Big screen mode for the couch.** Large text and large buttons that work with a gamepad alone, or with the
  arrow keys, Enter and Escape. Join voice channels, change how loud people are, watch streams and
  send a quick answer. X mutes and Y deafens. Null9 hears the gamepad only while it is in front, so a press in a
  game does nothing here. Choose it in the settings under Look, where you can also have Null9 start in it.
  An Android TV starts in it, with a sign-in page for the remote. There you only listen, and the screen stays on
  while you watch a stream. Nobody has tried this on a real TV yet, so please tell us how it goes.

## Streams

- **A light picture for slow connections.** When your graphics card encodes your share or stream and your upload has
  room, Null9 sends a second, smaller picture of 540 lines. Viewers with a slow connection get that one, and all others
  stay sharp. The small pictures of several streams use it too. To choose yourself, press the button for sharpness while
  you watch: "Automatic", "Sharp" or "Light". Not for H.265, or streams from OBS.
- **Cover your screen with a card.** While you share or stream, press "Cover", or a key of your own. Viewers stay and see
  a card instead of your screen: a few words on a color, or a picture of yours, from the page "Streams" in the settings. Null9
  says "Viewers see the pause card" once it is up. Look for that before you open something private. The sound of your computer
  stops meanwhile, unless you choose otherwise. Your microphone stays as it is. In some shares viewers see "Paused" and no
  picture instead of the card, such as from a phone. Not for streams from OBS, which has scenes for this.
- **Zoom in for your viewers.** While you share a screen or a window, press "Zoom in", or hold a key that you choose
  under "Hotkeys". Everyone who watches then sees the part around your mouse twice as large. It works on GNOME and KDE under
  Wayland, and on Windows while your graphics card encodes the share. Null9 settings, under "Streams", say why if it can't.
  Not for streams from OBS.
- **Share only a part of your screen.** Choose a whole screen to share or stream, press "A part of it", and draw a frame on the
  picture of your screen. Viewers see only what is inside it, such as your game on a very wide screen. "Move the frame" changes
  it later, and viewers see the pause card meanwhile. The same happens when your screen changes its size, until you have
  looked at the frame again. What opens inside the frame is seen too, such as a notification. It needs Wayland, or Windows
  with a graphics card that encodes the share.
- **Apps that cover your screen, on Windows.** Choose apps under Streams in the settings, such as your mail. While you share a
  whole screen and a window of one of them is open on it, viewers see the pause card. Your picture comes back about a second after it is
  gone, and a sign on your screen tells you meanwhile. It can't hide everything, such as your mail in a browser, and the
  settings say what. To be sure, share a single window.
- **How your stream went.** After a stream, a line in the call panel leads to a page with its length, how many
  watched, and when your connection or your computer was too slow. It names no viewers, and only you can see it. The last
  ten stay on your device until you delete them or sign out. Streams from OBS, under Wayland and from a graphics card's
  encoder have no numbers about the picture yet.
- **Hear when someone goes live.** Choose "Tell me when they go live" under "Only for you" in the
  menu of a person. They are not told. A click on the notification opens their stream. Nothing comes during do not
  disturb, for a channel that you muted or set to nothing, or twice within 10 minutes.
- **You choose who hears of your stream.** "Tell people who follow me" is on when you start a stream, and off
  when you share your screen in a call. Null9 never says whether anyone follows you.
- **Plan a stream.** Say on the Streams page what you will stream and when. It stands there for two weeks before,
  in each person's own time, for people who can see the channel. You can plan five, and change them or
  call them off.
- **"Remind me"** under a planned stream tells you 15 minutes before it starts, and once more when it is live,
  also if that is early. Others see that you want to watch.
- **Streamer mode holds this back too.** You can turn it on there, and it then never says who it is.
- Hearing of streams and planning them need an update of the server.
- **Reactions on streams.** Press the new button at a stream that you watch and pick an emoji, also one of the server's
  own. It floats up over the picture for everyone who watches. Whoever streams sees it in the panel of
  their stream and over their preview. You can turn reactions off for yourself. The person who runs
  the server has to update it first.
- **Watch a video together.** Press "Watch a video" on the page "Streams", or "Watch together" under "Activities"
  in a call, and paste a link to a video on YouTube. Everyone who watches follows the same moment, and anyone can
  pause and skip, unless you turn that off. The video plays inside Null9, in YouTube's own player, after
  you agreed to load it: YouTube sees your internet address and may show its own ads. On Linux this needs
  WebKitGTK 4.1. Without it, the video opens in your browser. Everyone who can see the channel can read the
  chat, and the server knows which video it is. The person who runs the server has to update it first.

## Chat

- A voice can read new messages to you while you play. Turn on "Read messages to me" under
  Notifications in the settings, and pick the channels. Only you hear it, the voice is made on your
  device, and it waits while someone in your call talks. Keys to skip a message and to turn it off
  and on are under Hotkeys. They work during a call. Private messages are read only if you turn that
  on too, and never in streamer mode.

- **Long pastes become a file.** Paste more than 25 lines or 2,000 characters, and they go with your
  message as a text file. "Keep it as text" undoes that, if the text fits into a message. Type over
  the name to give the file another one.
- **Text files show their first ten lines** with numbers. Open one to see all of it, search in it and
  copy it. Press a line number to copy a link that leads others to that line. Long lines go on to the
  side, or below each other with "Break long lines". Ctrl+G goes to a line by its number.
- **Keep what you decided.** Choose "Keep" and "Mark as decided" in the menu of a message, and say in
  one line what was decided. The channel lists its decisions behind the pin at its top, and each one
  leads back to the talk before it. A new decision can replace an older one, which is then crossed out.
- **Find a picture by its words.** Null9 on your computer reads the words in a picture that you send in a
  channel, and Search finds it for everyone who can see the channel. Press "Words" beside the picture to see them or to
  take them out, also after sending. "Files" in the settings turns it off. Pictures sent earlier are not read.
- **Tasks.** Turn a message into a task, or add one from the plus. Give it to someone and pick a day if you
  like. The open ones are under "Kept here" at the top of the channel.
- Whoever gets a task is told once, and can hand it back. Ticking one off can be undone, and what is done
  can be looked up.
- When the message behind a task is deleted, its words go from the task too. Moderators can delete a task, and
  the server's log says so.
- **Something broke.** When the game server is down, choose "Something broke…" at the end of the plus beside the
  message box. Say in one line what is wrong, who should know and who is in charge. It makes a text
  channel and a voice channel that stand first under "Broken now", and tells that role once. It is also in the
  menu of a game server that doesn't answer.
- The timeline beside the channel says who did what and when. Add any message to it from the message's menu, or
  type an entry. Whoever has the permission can take over.
- "It works again…" opens a write-up with the times already in it. You say what happened, and nothing is written for
  you. What is left to do becomes tasks. Post it in a channel, or save it as a file. Before
  you post, it says how many people will read it who couldn't see the channel.
- Afterwards the channel stays to read, and can be opened again. The owner gives the right to do this to roles,
  as "Open channels when something breaks". Whoever runs the server has to update it first.
- **Forms.** A text channel can have up to 3 forms, so that a bug report always says what is needed. "Fill in the
  form" stands above the message box, and what you wrote shows as a list that people answer in its thread.
- Close a form halfway and go on later: it stays on your device until you send it or sign out. Added files stay
  only while Null9 runs. Everyone who can see the channel reads what you send, so put no passwords in it.
- Make a form in the settings of a channel. A bug report and a request are ready to use, and "Only with the
  form" lets nothing else start there. Threads stay free. Whoever runs the server has to update it first.
- **Your own short commands.** Save a text that you need often under a short word, such as the rules of your
  server under `/rules`. Type it at the start of a message, and the text stands in the message box. Nothing is sent
  before you send it. Make them in Null9 settings under "Short commands", or from the menu of your own message under
  "Keep". You can have 50, and say where the cursor goes. They follow your
  account to your other devices, so whoever runs the server could read them. Keep no passwords in them.
- **Ask your own AI.** If whoever runs your server connected a model to it, people who manage the
  server can allow it in a text channel. Then write `@ai` and a question, and the answer comes in a
  thread, in a frame that no person can have. A sign beside the channel's name says that it is
  allowed, and before your first question Null9 tells you what the model gets. Nothing written
  before it was allowed is given to it, and deleting a message deletes the answers that used it.

## Game nights

- **Ready check.** Open "Activities" in a call, or "More" on a phone, and ask everyone whether they
  are ready. One press answers, from any page, from a notification or with a key that you set under
  "Hotkeys". The card shows who is missing, and says so after 2 minutes. Each person hears a short sound
  from their own app, never through the call, and can turn it off. In the command line interface, type
  `/ready`.
- **Split a call into teams.** Open "Activities" in a call, or "More" on a phone, and shuffle people
  into 2 to 8 teams, or put them where you want them. Everyone moves to their team's own channel,
  and "Bring everyone back" ends it. This needs the permission to move people.
- Show the teams to everyone in the call without moving anyone. Anyone in the call can do that.
- Whoever is sharing or streaming is asked before they are moved, and everyone arrives muted.
- **Timer.** Start a countdown that everyone in your voice channel sees, from 1 minute to 4 hours.
  It can repeat with breaks. Someone who joins later sees the right time, and a wrong clock on
  a computer changes nothing. Each person hears a short sound at the end from their own app, never
  through the call, and can turn it off. The person who started the timer can stop it, and so can
  anyone who may move people. In the command line interface, type `/timer 15`.
- **Counters.** Count deaths, wins or dropped eggs together. Each channel can have up to 20, and two people
  who press at once both count. Start one with "Counter" under "Activities" in a call, or with "Add a counter" in the
  plus of a text channel. The last person who changed one can undo it. The server keeps
  the name, the number and who changed it last.
- Set a hotkey to count while a game is in front. A short sound, which only you hear, says that it worked.
  On a Linux desktop with Wayland it works only during a call.
- Show a counter at the corner of your stream. Everyone who watches can hide it for themselves. For
  OBS, Null9 can keep the number in a text file on your computer.
- **Plan events.** "Events", below "Threads", shows what people on a server plan to do together,
  in your own time zone. Say "I'm coming" with one press, and take it back with another.
- Null9 reminds you 15 minutes before an event that you come to, and tells you when it gets a new
  time or is called off. You can turn the reminder off for one event, or for all of them in the
  settings under "Notifications".
- "Tell people in" shows an event in a text channel too, between the messages. Only people who can
  see its voice channel see it there.
- While an event runs, "Join voice" takes you to where people meet.
- A role can have the new permission "Plan events". At first only the owner, administrators and
  the ready-made role Moderator have it.
- Only people who can see the voice channel of an event see the event.
- **Vote on a game night.** "Plan a game night", in the plus beside the message box, asks a channel
  which game to play and when. Everyone chooses all that suits them. The winner becomes an event,
  and everyone who voted is told, with "I'm coming" on the notification.
- If there is a tie, whoever started the vote decides on the card. Everyone in the channel can see
  who chose what. Starting a vote takes the permission "Plan events".
- **Find a time that suits everyone.** "Find a time", in the plus beside the message box, asks a
  channel when people are free, on up to 14 days. Everyone marks their hours, in their own time
  zone, and Null9 shows which times suit most. "Plan it" makes an event with whoever is free.
- Everyone who can see the channel sees who is free when. The answers are deleted a week after
  the last day, and you can delete yours at any time.
- **Tournaments.** On the same page, behind a tab of their own: plan one for 2 to 32 people or
  teams, and Null9 works out who plays whom. The loser is out, or everyone plays everyone.
- Everyone who can see the channel of a tournament sees who plays next and every result. Whoever
  planned it enters the results, and can let the players enter their own.
- Null9 tells you when you can play, and against whom.
- **Game news.** When a game gets an update on Steam, a post in a channel says so, with a button to read it in
  your browser. Whoever manages the server chooses the games and their channels under "Game news" in its
  settings. The app offers the Steam games on your computer, and only the one that you choose leaves it.
- **Game servers.** "Servers" on the page "Games" shows which of your group's game servers run and how many
  people play, if whoever runs your Null9 server set that up.
- "Join" opens Steam at a game server. For other games, "Copy address" gives you what to paste.
- People with the new permission "Restart game servers" can restart one that hangs. Null9 first says who is
  playing, and everyone sees who did it. At first only the owner and administrators have it.

- Take a channel with you: "Save a copy" in the settings of a text channel makes pages with its
  messages, threads, pictures and files. Any browser opens them, without Null9 and without a
  connection. It takes a new permission, and the channel is told who saved it. For Windows and Linux.

### The game shelf

- **One place for what your group knows about its games.** "Game shelf" above the channels has a page for each game: how
  to join, mods, rules, maps, with text, pictures and files. Once you have "Games in common" too, both
  are behind "Games".
- **Some of it can be for a few roles only.** Whoever can't read a section is not told that there is one.
- **Addresses and passwords stay covered** until you press "Show". "Copy" works without showing
  them. In streamer mode they are covered while you write too.
- Whoever gets the permission "Edit the game shelf" can change it, and reads everything on it. They see how many people
  can read a section while they write, and Null9 asks before a password goes where everyone can read it.
- If two people change the same section, no text is lost. Earlier versions, and what was deleted, can come back
  for 30 days.
- Whoever runs the server can read all of it, also the passwords.

## At the table

- **Dice in a call.** "Activities" has "Dice and turns". Type dice such as `2d6+3 climbing`, or press them
  together, and everyone in the call sees what falls. The server rolls, so nobody can cheat with
  a changed app.
- **A list of turns.** Put everyone in the call on it, or add any name. The call shows whose turn it is, and
  tells you when it is yours, also on other pages.
- **A game master.** One person can keep the turns and roll dice that only they see. Everyone reads who it is.
- **Dice in text channels.** `/roll 2d6+3` sends what fell as a message.
- **A whiteboard in a call.** "Activities" has "Whiteboard". Everyone in the call draws on it at once, with lines,
  shapes, words and a pointer that fades. Start empty, or on a picture such as a map. On a computer it can have
  a window of its own or the whole screen. On a phone, turn the phone and fill the screen.
- Press "Keep", and the board stays in the voice channel under "Kept here", where you can open it again. Any other
  board is deleted 10 minutes after the last person left the call.
- Whoever runs the server can read a whiteboard, unlike your voices. The app says so beside its name the whole time.

## New people

- **Invites as links.** The page of an invite opens Null9 with the invite filled in. Null9 says
  which server it is for, and asks before it contacts it. You can also paste the whole address
  of that page.
- **Invites as picture codes.** A new invite shows a code for a phone's camera, next to its link. The
  code goes away once the invite is used up or has ended. New invites work for one person and for a
  day unless you pick something else. Streamer mode hides the code and the link.
- **Guests.** Let a friend into one call without an account. Pick "Invite a guest" in the menu of a voice channel, or "To one
  call, as a guest" when you invite people, and send the link. Your friend opens it in Null9, types a name and is in the call, muted at first.
  Everyone sees "Guest of" and your name next to theirs. The pass ends when you say, after a day at most, or once you end it.
- Guests hear the call and see shares and cameras. They can't see your other channels, messages or members. Making passes is a
  permission of its own, "Invite guests", which only the owner and administrators have at first.
- Move in from Discord or TeamSpeak. Null9 copies the channels, their order and topics, and the
  roles with what they may do. You see all of it first and untick what you don't want. Then all
  of it is made at once, or nothing. Find it under "Add a server", or in the settings of a server
  on the page "Server". Nobody becomes an administrator by moving in.
- **Night voice.** When others sleep, press "Microphone" in a call and turn on "Night voice". Talk softly,
  and others hear you about as loud as always. A laugh doesn't get louder. If your room is not quiet, they
  hear more of it too, and Null9 tells you. It goes off when you leave the call. On Windows and Linux.
- **Start from a ready-made server.** "Make a server" asks what it is for: gaming, a project or a
  family. You see its channels and roles first, and what each role can do. Rename or untick what you
  like.
- Bring both your Discord and your TeamSpeak server into one Null9 server. Each goes into a group of its
  own with its old groups inside, so they stay apart.

- **Sign in with your own login.** If your server has a login service, such as Authentik, Keycloak or
  Authelia, you can sign in there instead of with a Null9 password. Null9 opens your browser for it and
  never sees that password. An account that you have already can be tied to your login, under "Account"
  in the settings. Its Null9 password ends with that, and all its other sign-ins.

## Make it yours

- Choose a color for your name and a frame around your picture. In the settings, open
  "Profile". Where a role gives your name a color, people see that color.
- Put a banner at the top of your profile, and pick which part of a picture it shows.
- If you would rather not see the effects, frames or banners of others, turn them off on the
  page "Look", under "What others may show you".
- Moderators can turn off someone's banner on their server, from the menu of that person.
- Share the sounds of the app as a sound pack: post it in a channel, keep it on your server for
  everyone, or save it as a file. "Voice and sound" has it all in one place.
- Listen to a pack before you use it. "Undo" brings back the sounds that you had.
- **Easier reading.** The page "Look" now begins with more space between letters, words and lines, in three
  steps, and a second font, OpenDyslexic. Choose them for messages only or for the whole app. It is
  yours alone: no theme changes it, and it is not shared with one.
- **Tell signs apart without their color.** What a moderator muted or stopped now stands on a filled ground,
  and your own mute stays a plain microphone. The sign for the encryption has another icon for each state,
  and the theme and the interface that you chose have a tick.
- **Start Null9 where you want.** It can open a channel, or join your usual voice channel. You always
  join muted, and people see you there as soon as Null9 starts. If it can't join, it says why once. The
  choice is under "Start and window" in the settings, on a phone under "Start", and stays on this device.
  A notification, a link or an update joins nothing.
- **Settings for each game:** give a game its own talk key, its own way to open your microphone, and
  its own volumes. Null9 switches when the game starts, and back when it ends. Turn it on under
  "Games" in the settings, on Windows and Linux. If a switch would let your voice open the
  microphone, you are muted first and Null9 says why. On Linux with Wayland, only volumes switch.
- One theme for the day, one for the night. Null9 changes with your system, or at two times that you
  set, and never while you type or have a menu open. You find it under Look, in the settings.

## For hosts

- If you run a Null9 server, the app tells you before its disk, its memory or its line runs full. Each
  warning comes once, on your computer or your phone.
- "Health" in the server's settings shows how the machine does now and how it did in the last 7 days.
- The same page shows how the nightly backups do. The app tells you when a backup or its weekly test fails, and
  when there was no good backup for 3 days.
- News of games is off until you turn it on at the machine. "Health" says how, and what Steam then sees: the
  internet address of your server and the chosen games, and nothing about people.
- An update from the app first tries the new version on a copy of your database. If it does not
  start there, nobody is sent away. Update by hand and turn the update helper on once more to get this.
- Null9 can show your group's game servers, and restart them if you allow that. It is off until you list them on
  the machine, as the guide for self-hosting says. Then pick them under "Game servers" in the server's settings.
- **How your AI does.** "Health" shows whether the model that you connected answers, how long it
  takes and where it is allowed, and says what to do if something is wrong. "Ask a test question"
  tries it. It shows no questions of members.
- People can sign in with the login that your group has for everything. Set it up on the machine, as
  the guide for self-hosting says. "Accounts" in the server's settings shows who uses it. Someone who
  is removed there is out of Null9 within an hour, with Authelia within a day.
- **See what takes up space, and clear old large files.** "What takes up space" is behind "Server" in the
  server settings, for whoever may delete messages. It lists the files before anything goes, leaves out
  pinned ones and the photo wall, and can bring files back for 7 days. The messages stay. "Health" shows how much each
  server on the machine takes, without the names of files.

## Memories

- Make up badges for your group and give them to people, each with a few words about what it is
  for. They show on a person's profile in that server, below the roles.
- You are asked first. A badge that you were given is on no profile until you say "Show it", and you
  can hide it or give it back later. Whoever gave it isn't told.
- A new permission, "Make and give badges". At first only the owner and administrators have it. Roles
  get it on the page "Roles", and the badges of a server have their own page in its settings.
- **Days to celebrate.** Pick any day of the year that matters to you, and say what it is in your own words.
  On that day, the server you choose writes a message about it in one of its channels. Nobody else
  can add a day for you, and Null9 never asks for a year. You find it under "Profile" in the settings.
- Your years as a member can be celebrated too, if you turn that on for a server.
- In the message, "Take mine out" removes your entry at once. Removing the day takes it out of earlier messages too.
- People who may manage the server pick the channel, under "Server" in its settings. Until then, no days show.

## Sound

- **Place people around you.** You can hear each person in a call from their own
  side. Open the menu of the speaker, turn it on, and drag people to where you want them. It is meant for
  headphones. Only your device knows where you put them.

## Finding things again

- Find the files and links of a channel. The button with the pin opens "Kept here", and its new tab
  "Files" lists them, the newest first. You can look for one kind, one person or a name, and go to
  the message. "Make wider" gives the list more room. A link opens only when you press it.
