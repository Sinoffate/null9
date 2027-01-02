# Patch notes

## 0.4.0 - Not released yet

The first version of the app, for testing calls between a few people.

### New

- Sign in to a Null9 server, make an account from an invite, and make servers of your own.
- Turn on two-factor sign-in (2FA) in Null9 settings, under Account, with any authenticator
  app. Signing in then takes a code as well as your password. Save the recovery codes, in
  case you lose the app.
- Or use a security key, such as a YubiKey, on Windows, Linux and Android. Add it in the same
  place. Then signing in takes your password and a touch of the key. Add a second key as a
  spare. The person who runs the server has to update it first.
- Or use a certificate on a smart card, or in the smart card part of a YubiKey. Then signing in
  takes your password, the card and its PIN. The certificate stays on the card. On Android
  this works with YubiKeys only.
- Write in text channels, reply in threads, mention people, and edit or delete your
  messages. What you write while offline is sent once the connection is back.
- Format messages with Markdown: bold, italics, lists, quotes, links and coloured code.
- Type @ to choose who to mention from a list, with the arrow keys and Enter or with a press.
  You can also write a username or display name yourself, with or without capitals.
- Choose a join sound of up to 10 seconds in Null9 settings, under Account. Everyone in a voice
  channel hears it when you join, and so do you. It has to be a WAV file for now. How loud you
  hear these is under Voice and sound, and moderators can turn someone's off.
- See who is typing in a channel or thread. If you don't want others to see when you are,
  turn it off in Null9 settings, under Account.
- Let others see which game you play, with details from the game such as the map or the size of
  your party. It is off until you turn it on in Null9 settings, under Activity, and pick the
  games to show, one by one or all at once. Discord may miss a game's details while this is on.
- Poke someone who is online, with a few words if you like: right-click them in the list of
  people or in a call. Null9 opens a window for them and flashes on their taskbar. You can turn
  pokes to you off in Null9 settings, under Notifications, or block one person. Roles decide who
  may poke. The person who runs the server has to update it first.
- React to messages with an emoji, and see who reacted.
- Share files and pictures, up to ten with a message, and save what others share. Photos lose
  their place, time and camera details before they are sent, unless you turn that off.
- When something goes wrong, open the debug log under Updates, also before you sign in. The app
  writes down errors and how it is doing, but never messages, names, keys or sound. You can read
  all of it, and save it to a file to give to someone. Null9 never sends it anywhere, and you can
  turn it off in the settings.
- Search for old messages, see the threads you follow in one list, and make channels.
- Give people roles that say what they can do, make exceptions for one channel or one
  person, and see who a change affects before you save it.
- Set each part of a permission on its own, such as making channels without deleting them.
  Press a permission to see its parts, or look for one by name. Copy what another role says,
  or the permissions of another channel or group. The person who runs the server has to
  update it first. Nobody gains or loses anything with that.
- Set how much a role's people may do: their longest timeout or ban, the size of their files,
  how many temporary channels they have at once, how far their invites go, and the quality of
  what they share. With several roles, the most generous limit counts. The person who runs the
  server has to update it first.
- Choose when a ban ends by itself, for example after 3 days. That needs the server update too.
- Let a role say "Never" about a permission, for example to make a role for people who may not
  write or talk. It beats their other roles and every channel. Administrators can also choose
  "Always", which no channel can deny. Press a permission of a role to choose. Before you save,
  Null9 says who loses something and which private channels it opens. The person who runs the
  server has to update it first.
- Give someone a role in one channel or group only, such as Channel Admin, under "Channel
  permissions" in the server settings. Null9 says first what they will be able to do there and
  whom they will rank above. Whoever makes a temporary channel can get such a role in it by
  itself. The person who runs the server has to update it first.
- Choose for each role who can remove, time out, mute, move or whisper to its people, and which
  other roles may hand it out. You can also let a role have a permission without giving it to
  others. All of it is on the page of the role. Before others can hand out more than now, Null9
  asks. The person who runs the server has to update it first, and nothing changes until you
  choose something.
- Ask why someone can or cannot do something, and see the channel list as they do.
- Read in the log who changed what on a server, who joined with whose invite and who left.
  Press the arrow beside an entry for every detail, such as what a setting was before. Narrow
  the log down to one channel or to the last day, week or month. The person who runs the server
  has to update it first.
- Make a channel with the + beside a heading in the list of channels, or with a right click
  there. A name is enough.
- Arrange the list of channels: drag channels and groups to a new place, or use the menu
  behind a right click or a long press. Rename them right there, and undo a move.
- Find your own call in a long list of channels: when you join, the list scrolls to your channel
  and the first people in it, unless you scroll away.
- Find a page of the settings faster: they stand under headings, in Null9 settings and in the
  settings of a server.
- Find your way in menus faster: they are smaller, say at the top who or what they are about,
  and have icons and lines between groups. What deletes or removes something is red.
- Put headings, lines and gaps between channels to sort a long list.
- Close a group of channels with a press on its heading, and open it again the same way. Null9
  remembers it on all your devices. A closed group still shows the channel you have open and the
  call you are in, and says when something is new.
- Change everything about a channel in one window: its name, what it is for, its look, its
  group and its sound. It is in the channel's menu and at the top of the open channel.
- Give a channel an emoji and its icon a color. You can hide them for yourself.
- Make private channels, and put channels in groups that share their permissions.
- Choose the bitrate of a voice channel, and whether it is for talking or for music. It is
  in the advanced settings of a new channel, and you can change it later.
- Make a temporary voice channel, for example for one match, and choose how many people fit
  in it. It goes away 5 minutes after the last person leaves. Only the owner and
  administrators can make them until you give a role that permission in a group.
- Move people who have been away for a while to a voice channel of your choice, muted. Turn it
  on in the server's settings, under "Away channel". Each person's own app notices it and asks
  first, and tells the server nothing but that they moved. Whoever shares a screen stays.
- Choose which roles can see a new channel, and which can send messages in it or join it.
- Moderate a server: time people out, remove or ban them, and read a log of who changed
  what.
- Moderate a call: mute someone for everyone, move them to another voice channel, or take
  them out. They see who did it, and nobody's microphone ever turns on by itself.
- Rename a server, and limit how much people send when they share a screen.
- See what is being built, what is planned and new ideas: "Open the feature list" on the
  Updates page opens it in your browser.
- Read the licences of the parts that Null9 is made of, below the patch notes.
- Make invites that give a role, and see and delete the invites that still work.
- Get a notification on Windows and Linux when someone mentions you or answers in a thread
  you follow. Choose how much you want from each server and channel, or turn on do not
  disturb. Your choices follow you to your other devices.
- Mute the notifications of one text channel, or of all text channels at once: right-click a
  channel or the "Text" heading, or press the bell at the top of a channel. Unmuting brings your
  earlier choices back. The person who runs the server has to update it first.
- Get them on Android too, even with the app closed. This needs no Google services and is
  off until you turn it on. A locked phone shows no names or text unless you want it to.
- Click a voice channel to join it, and click another one to move there, as muted as you
  were. A right click, or a long press on a phone, opens it without joining.
- Stay in a voice channel while you read and write elsewhere.
- Pick a profile picture, still or moving, and write a few words about yourself. Click
  someone's picture or their name in the people list to see their profile. Moving pictures
  play when you point at them, always or never, as you choose.
- New to Null9? After you make an account, a few short notes show you where to talk, write and
  share your screen. Skip them whenever you like. "Show the tour" in Null9 settings, under
  Updates, brings them back.
- Make the app your own: pick a theme, change its colors and layout, and share it with
  others as a file.
- Use the same settings on all your devices. Your look, your themes, the interface you picked and
  similar choices follow your account to every computer and phone where you sign in. The
  microphone, hotkeys and privacy choices stay on each device, and so do the pictures in
  themes. Turn it off for a device in Null9 settings, under Account. The person who runs the
  server has to update it first.
- Post your theme in a channel with "Post in a channel" in the look settings. Others see a
  small preview and can switch to it with one press, and undo that.
- See the themes that people shared on a server, and share yours there, with "Themes on" at
  the top of the look settings. This needs the newest server.
- Put a picture of your own behind the messages with "Use your own picture" in the look
  settings. It goes along when you share the theme. Older versions can not read such a theme.
- Pick one of ten new themes that draw a scene behind your messages, such as a neon grid, a
  night city or northern lights. Change the scene and its color, or turn it off.
- Turn the whole app into an old radio: turn the needle to look into voice channels, and people
  glow as they talk. Pick it on Windows, Linux or Android in Null9 settings, under Look. "Normal
  view" at the top always leads back.
- Or turn the app into the sea: voice channels lie deeper and deeper, people are fish, and new
  messages come in bottles. Pick "Dive" in the same place.
- Or sit around a campfire: the people in your call are around the fire, which leans to whoever
  talks. Pick "Campfire" in the same place.
- Or walk into an arcade hall: every voice channel is a machine, with its people around it and
  shared screens on its glass. Pick "Arcade hall" in the same place, also on Android.
- Tired of a clean app? Choose "The Grim Engine" under Interface in the look settings:
  skulls, candles and sixty switches that do nothing. Your calls and
  messages work as always, and "Normal view" at the top brings you back.
- Parts of the Grim Engine now break, and five small games mend them. The duck also does
  repairs. Messages and the buttons of the call never break.
- Or look out at an eerie street in a cartoon style: voice channels are wires, the people in your
  call stand below yours, and channels are old monitors. Pick "Power lines" in the same place.
- Or take a seat on the bridge of a starship: channels are decks, your call is the crew, and a
  shared screen is on the main screen. Pick "Starship bridge" in the same place.
- Pick "Nostalgia" for the green look of the early 2000s, or give a theme of your own the
  same raised buttons.
- Turn the whole app into an old role-playing game, under Look in the settings.
  The people in your call are your party, and unread messages are a monster that you beat by
  reading. "Normal view" at the top brings you back.
- Or read your server as a newspaper, in the same place. The newest message is the headline,
  and other channels are the stories beside it. It comes as a light and a dark edition.
- All of these also come to Android, drawn for a phone. "Edge bar" is a strip at the right there:
  the people in the call, how much is new, and mute, deafen and leave, beside whatever you read.
- Join a call that is encrypted between the people in it. The app checks that by itself,
  shows how it is doing from the moment you join, and tells you what to do if something goes
  wrong. Nothing is ever sent or played without encryption.
- If you want to be sure who is behind a name, compare a code with them once, and the app
  knows their device in every later call. It warns you when a person you verified comes
  with another device, or when someone looks like them but is not. The settings list whom
  you verified, and you can take it back there.
- Choose your microphone and speaker, mute yourself, or deafen the whole call. On Windows and
  Linux, a short sound tells you what happened.
- The sounds for muting, joining and leaving are played like instruments: a gentle electric
  piano, or in the settings a wooden mallet, bells or an old game console.
- See who is muted or deafened, by the icons beside their name in a voice channel, also from
  outside the call. A red microphone means that a moderator muted them.
- Hear when you join a call, and when someone else joins or leaves it, on Windows and Linux.
  Each sound has its own volume, and you can pick another one for it.
- Test your microphone, and choose if it opens when you speak or while you hold a key,
  also when a game is in front. On a phone, hold a large button instead, or press it once to
  talk and again to stop. The call bar always says whether others hear you.
- On Windows and Linux, streams, shared screens and cameras don't load while Null9 is minimized or beside
  the clock. Their sound goes on. A stream in a window of its own keeps playing. On Linux with Wayland they still load.
- On Android, streams, shared screens and cameras don't load while the screen is off or another app is in
  front. Their sound goes on, and the picture is back when you are. That saves battery and data.
- On Android, a call goes on while the screen is off or another app is in front. A notification
  says meanwhile whether your microphone is open.
- Join a call to listen when the system blocks your microphone or none is connected. Null9
  says so and helps you allow it, without leaving the call.
- When you can't join a call, see whether the server's calls are down, it refused you, or a
  firewall may be in the way.
- Set your own hotkeys to mute, deafen, leave a call and share your screen on Windows and
  Linux, also when a game is in front. Others change the channel and open the search.
- Keyboards, fans and barking dogs are taken out of your voice before it is sent, on Windows
  and Linux. You can turn this down or off in the settings.
- See who can read the open channel, online and offline, in a list on the right. Make it
  wider or narrower by its edge, or close it.
- Null9 opens where you left it: on the same monitor, in the same place and size, also after
  an update. If that monitor is gone, it opens on the nearest one. On Linux with Wayland, the
  desktop chooses the place, and only the size comes back.
- Keep Null9 beside the clock when you minimize or close its window, and stay in your call.
  Both are off until you turn them on in Null9 settings, under Window. On Linux this needs a
  desktop with tray icons, and minimizing to them needs X11.
- Less empty space: messages that one person sends within five minutes stand under one name,
  and lists, headers and the call page are tighter. If you like it wider, choose "Roomy"
  under "Spacing" in the look settings.
- Open a second channel, call or shared screen beside the first in a wide window, with the
  button at the top of a channel or a right click in the list.
- Give roles a color. People's names have the color of their highest role that has one.
- People who are online stand under their highest role in the people list. A switch in each role
  hides it there, and its people then stand under their next role. The person who runs the server
  has to update it first to hide roles.
- See who is in each voice channel, who is talking, and who shares a screen there, without
  joining. You hear them only once you join.
- Change how loud each person is for you: right click them in a voice channel, or hold a finger
  on them on a phone.
- Even out voices: quiet and loud people come closer to the same volume, only for you. It is off
  until you turn it on in Null9 settings, under Voice and sound. The volume you set for a
  person still counts.
- Null9 tells you once in a call when you are hard to hear, or when your voice is distorted. It
  checks that on your device, and never while you are muted. You can turn it off in the same
  place. On Android it only notices when you are hard to hear.
- Be a priority speaker: in a call, choose "Priority speaker" under "More", and everyone else is
  quieter for a moment whenever you talk. Your role has to allow it. How much quieter others
  get for you is in Null9 settings, under Voice and sound. This needs the newest server.
- Play short sounds into a call from your own soundboard, on Windows and Linux. Add WAV, OGG or
  MP3 files of up to 15 seconds in Null9 settings, under Soundboard, and give each a key if you
  like. You see who plays a sound, and can turn soundboards down or off without losing voices.
  Everyone in the call needs this version. An older one plays no sounds, and warns of a problem
  with that person's sound, although their voice is fine.
- Record a call to a file on your own computer, on Windows and Linux, under "More" in the call.
  Everyone sees who records, and hears a sound when it starts. Someone's voice is only in the
  file once their app shows that. A server can ask people not to record.
- Whisper to some people or channels while you hold a key, on Windows and Linux. Choose who
  hears it, and the key, in Null9 settings, under Whispers. You see who hears you, and who
  whispers to you. You can turn whispers off, or block them from one person.
- Watch a shared screen without joining voice: press Watch beside whoever shares. Everyone who
  watches is on a list that all of them can see, and you can take someone out of your share.
- Stream your screen without joining voice: Streams, at the top of the list of channels, shows
  who streams and starts a stream of your own. You hear nobody, and your microphone stays off.
  You can join and leave voice meanwhile. "Share sound too" sends what your computer plays
  along, without the call.
- Let people who only watch hear you: turn on "Viewers hear your mic" where you stop your share
  or stream. Turning it off mutes you just for them. It is off whenever you start, people in the
  same voice channel hear you only once, and they see that viewers hear your microphone. This
  needs the newest server.
- Every stream has a chat beside the picture, also in a window of its own. It stays open when
  the stream ends, and you find it later under Ended streams. A screen that someone shares
  from inside a call is under Streams too, with a chat.
- Watch up to 15 shared screens and streams at once. Those that you scroll out of sight don't use
  your connection. Click one to make it large, or open each in a window of its own. If your
  connection is too slow for all of them, some pause so that the rest stays clear. The person
  who runs the server has to update it first.
- Share a screen or a window from Windows or Linux, at the resolution and frame rate you pick
  from a list, with normal 16:9 and ultrawide 21:9 sizes, or at any other. Null9 checks your upload while you choose, and recommends settings that should
  stay smooth. The result stays on your device.
- The share window starts with the settings you used last, for shares and streams alike. You only
  pick the screen or window again.
- Stream from OBS into a voice channel on Windows and Linux: choose it in the share window, and
  enter the address and token from there in OBS once. Your stream is encrypted on your
  computer, and OBS's picture goes out as it is.
- On Windows, and on Linux with Wayland, your graphics card can encode what you share, with
  NVIDIA NVENC or on AMD and Intel graphics. Choose the encoder and the NVENC preset in the
  share window.
  Null9 then recommends 1080 lines at 60 frames per second for games, on ultrawide screens too.
- On Windows, your graphics card can decode the streams you watch, in H.264 or AV1, when the
  person who shares encodes on theirs. The processor takes over when that doesn't work. You can
  turn it off in Null9 settings, under Streams.
- On Windows, showing large streams takes much less work from your processor, because your
  graphics card now makes their colors.
- Share sound too: switch it on in the share window. With a window, viewers hear only its
  program. With a screen, they hear all but Null9, so nobody hears themselves. Viewers choose
  how loud each share is for them, with the speaker icon above it. Windows needs version 2004
  or newer.
- Share an HDR screen or game from Windows without it looking washed out to others.
- On Windows, a share starts even while the computer is busy, instead of ending at once.
- On Linux, the app no longer ends now and then when you leave a stream or a camera goes away.
- On Linux, closing the window of a stream no longer ends the app now and then. A screenshot that
  you start while Null9 is minimized can be closed again.
- On Windows, shares and streams that your graphics card encodes no longer stop for a moment
  again and again, above all while a game keeps the card busy.
- On Windows, what you share with your graphics card reaches viewers a little sooner. While nothing
  moves on your screen, it also takes less data and less work from the card.
- Watch a shared screen in full screen. On Windows and Linux you can also open it in a window
  of its own, to keep it on another monitor while you chat or minimize Null9.
- See what you share or stream while it goes on: press "Show preview" in the panel of your
  share. Only you see it. It is sharp and smooth, with up to 30 pictures a second, also in a
  window of its own.
- Streamer mode turns on by itself while you stream or share your screen. It hides the server's
  address, invites and sign-in codes, and holds message notifications and pokes back. For
  streaming to another site, turn it on for good in Null9 settings, under "Streamer mode".
- See how the connection of a stream does, and who watches it: hold the mouse over the icon
  above the picture, or press it. It also says what to look at when a stream stutters, what the
  person who shares encodes with, and what your device decodes with.
- See how much you send while you share or stream: a line such as "Sending 4.8 of up to 28.0 Mbps" stands
  in the panel of your share. The icon there has the rest, now also with a graphics card's encoder and under Wayland.
- See the ping of the call you are in. Hold the mouse over it, or press it, for packet loss,
  jitter and more in both directions. It turns into a warning when something is wrong.
- Find out why a call sounds bad: press the button behind the ping, or the one in Null9
  settings, under Voice and sound. Say a sentence, and hear it come back from the server the way
  others would. Null9 then says in one sentence what is wrong and what to do. Nobody in the call
  hears you meanwhile, and the server can't listen. The person who runs the server has to update
  it first. Without that, your voice only goes around in your own device.
- As the owner or an administrator of a server, see the ping and packet loss of everyone in a
  call: below their name in the call, and behind a right click in the list of channels. A sign
  there marks a bad connection. Their app has to be new enough too, and the person who runs the
  server has to update it first.
- See who runs a server, how to reach them and its youngest age before you make an account.
- Delete your account, with your messages and files, from the new Account page.
- Handing a server over to someone else, or deleting it, asks for your password, and for your
  second step if you have one.
- Read what changed in each version, and check whether a newer one is out. If you say
  yes, Null9 also checks when it starts.
- Install a new version from the Updates page. Nothing changes until you restart Null9, or
  on Android, until you say yes when Android asks.
- Updates on nearly every Android phone are about a third as large, because the app no longer
  downloads what only other kinds of processor need.
- Updates on Linux are about a fifth smaller.
- If F-Droid or another app store installed Null9, it also updates it, and the Updates page says so.
- Choose on the Updates page whether you get stable versions, or test versions with the newest
  changes. On Android, you change by installing the other one.
- Null9 has its own icon on Windows and Android.
- The Android app also installs on an Android TV, stands in the TV's menu and works with the
  remote. A large view for the couch comes later.
- Null9 is lighter than in the first test versions. It rests while you don't use it, has less to
  do when messages arrive, people come online or you move a slider, and themes with a scene
  behind the messages cost much less. The app for Android is less than half as large. On
  Windows and Linux, the strong noise removal rests while your microphone is closed. On Linux,
  the line around the window no longer doubles the work of drawing.
- Use Null9 as a command line. Type to talk, or type / to join a channel,
  mute, search and more. Choose it in Null9 settings, under Look. "Normal view" at the top
  brings you back.
- Another interface, the edge bar: a narrow bar at the edge of the screen, above other windows,
  with who is in the call and the call buttons. Not under Wayland.
- The settings, search, streams and every menu and window now match the interface you chose,
  with its colors, headings and backdrop.
- The title bar of the window has the colors of your theme too, or the look of your interface.
  To get the system's own back, go to Window in Null9 settings.

### For people who run a server

- See which version your server runs, whether a newer one is out and what changed in it,
  under Updates in the server's settings. Only accounts that can create servers see this.
- Update the server from there with one button, once you turned that on. It backs up the
  database first, and goes back by itself if the new version does not start. "Update from
  the app" in the guide for running your own server says how.
- A server that you built by hand hears about new test versions too, instead of "No newer
  version is out".
- Updating from the app no longer tries to install an older version on a server that you built by
  hand, if its machine is set to a time zone west of Greenwich. To get this, update by hand and
  turn updates from the app on again.
- Let the server back itself up every night, to a second disk too if you like. Once a week it
  tries whether the newest backup works. It is off until you turn it on: "Back up every night"
  in the guide for running your own server says how. If you update from the app, turn that on
  again too, so that the backups follow each update.
- The setup scripts stop when you run them in a second copy of the server's folder, and name
  the right one.
- Setting up a server of your own takes one command and five questions now. It gets the finished server, and says what
  your machine still needs: "Set it up with one command" in the self-hosting guide.
- The server needs less memory, and gives the machine it runs on less to do, above all while
  people are in calls and while they join or leave.

### Known problems

- On Linux with Wayland, sharing works on GNOME and KDE Plasma 5 in our tests, but has not
  been tried on a computer with a graphics card yet.
- Calls and screen sharing have not been tried on Windows or Android yet.
- On Android, you cannot share your screen, and notifications have only been tried on a
  simulated phone.
