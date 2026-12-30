# Screens for guests

**Status:** Proposals for [#741](https://github.com/Sinoffate/null9/issues/741). The project owner agreed to
[the feature](../plans/chat-and-hosting.md#guest-pass) on 2026-12-30 and has not seen the screens yet. What a guest may
do is set in [guests](../guests.md), which counts over this page. What the screens added is listed under
[beyond the design](#beyond-the-design). The server's half is [#742](https://github.com/Sinoffate/null9/issues/742), the
app's [#743](https://github.com/Sinoffate/null9/issues/743).

The rules from [main screens](main-screens.md) hold here too. Names, addresses and numbers in the pictures are examples.

## Where to find them

The places follow [the map of the app](https://github.com/Sinoffate/null9/pull/675). Nothing is added to the main window.

| What | Where |
| --- | --- |
| Making a pass | "Invite people", with "To one call, as a guest". "Invite a guest" in the menu of a voice channel opens the same, with that channel filled in |
| The open passes | "Invites" in the settings of the server, below the invites |
| Muting a guest or taking them out | The menu of the guest, as for anyone |

- **"Invites" is there** for people who may make invites or guest passes, and shows only the part that they may use.
- **On an older server,** nothing about guests is there.

## Making a pass

![Choosing the channel, the end, how many people, and whether they may speak](desktop-guest-make.png)

- **One window for both kinds of invite,** so that nobody has to know beforehand which one they need.
- **The channel** is the one whose call the person is in. Only voice channels that they may join are offered.
- **"In 4 hours"** is chosen at first. The line below says the time on the clock. "At a time…" goes no further than 24 hours.
- **One person** is chosen at first, because whoever has the link first gets in.

![The pass as a picture code and a link](desktop-guest-pass.png)

- **The code is made on the device,** as for [other invites](https://github.com/Sinoffate/null9/pull/720). The link says less than the pass: it holds the address and
  the code, and no name.
- **The link is shown only now,** and the window says so. The server keeps no more than a hash of the code, so nobody can show it again later. Whoever lost it ends
  the pass and makes another.

![The open passes, below the invites](desktop-guest-passes.png)

- **Everyone sees their own passes** here. Whoever may manage invites sees all of them, and can end them.
- **Ending a pass** takes its guests out of the call, and the page says so. The question before it names them.
- **There is no "Show a code"** on a pass, unlike on an invite, because the link is gone once its window is closed.

![A pass that was used, hidden, ended or not made, and older apps in the call](desktop-guest-make-states.png)

- **An older app in the call** is named to whoever makes a pass, because the mark is missing there.
- **Guests turned off** by the host is said when someone makes a pass, as the server says it only then.

## Joining

Opening the link asks first, and shows only the address. Nothing was sent until then.

![What a guest sees before joining](desktop-guest-join.png)

- **All of it is on one page:** where, who invites, that no account is needed, until when, what a guest can do, that the call can be recorded, who runs the server and the youngest age. The
  page asks for a name, and never for an age.
- **"Join the call"** can be pressed once there is a name. The microphone is off at first.
- **"Someone in the call is recording now"** stands above the button while that is so, and comes and goes while the page is open. Members see it before they join too. It
  has no name, because the guest isn't in the call yet. Once they are, the sign names the person.
- **For a pass that is only for listening,** the third line says "You hear the call and see what is shared".

![Opening a guest pass in all its states](desktop-guest-join-states.png)

- **One answer for used, ended and wrong codes,** so that nobody can find out which codes exist.
- **A pass is used up only by getting in.** Nobody there, no room, a name in use and no connection cost nothing.
- **The name stays** in its field when it is refused, and the focus goes back to it.

## In the call

![A guest in a call, and their menu](desktop-guest-call.png)

- **"Lou came in, guest of Ann"** stands above the people for 10 seconds, with the sound for someone who joins. It takes no focus.
- **The menu of a guest** has the volume, "Mute only for you", "Compare codes" and "Moderate". Profile, message, poke, roles and "Only for you" are not there.
- **"Until 23:20"** is below the name in the call.

![The mark in the list, with long names, on a tile and in the overlay, and taking a guest out](desktop-guest-mark.png)

- **The mark** is a frame with a ticket and "Guest of Ann", blue as things that ask nobody for anything. It stands outside the name, and comes before every other sign.
- **A guest sees "Guest of Ann" on another guest** only while Ann is in the call. Otherwise the mark says "Guest".
- **It never gives way.** Names are cut off first, the guest's and the member's. "Guest" always stays. In the channel list it has a line of its own, so that it doesn't
  take room from the other signs.
- **Everywhere a name of the call is shown,** the mark is there too: the list of viewers, a tile, the overlay, streamer mode, notifications and the other interfaces.
- **Taking a guest out** asks once, because it ends the pass. If others came with the same pass, the question names them, and the button says so.

## What a guest has

![The call as the guest has it, 5 minutes before the end](desktop-guest-own.png)

- **A tab of its own** with a ticket, beside the servers that the person may have. In place of the channels it says what a guest is here.
- **Only what works is there:** mute, deafen, leave, "Microphone", "Speaker", and "Watch" on a share. Camera, share, raise hand, be right back, activities and "More" are not.
- **The menu of a person,** as a guest has it, holds only the volume, "Mute only for you" and "Compare codes".
- **Names have no role colors,** because the server doesn't tell a guest about roles.
- **"Leave" works at once,** as for everyone. That it uses up the pass stands beside it the whole time.
- **5 minutes before the end** the call panel says so, with one quiet sound. It says it again for the last minute, counting down. "All right" closes it.
  Only encryption and being moved come before it.

![The last minute, everyone gone, only listening, reconnecting, and each way it ends](desktop-guest-own-states.png)

- **A guest isn't told** that whoever invited them was muted, or who ended the pass.
- **Never hidden:** that someone records, what is wrong with the encryption, and what is wrong with the microphone. The guest gets the same signs in the same places as anyone.
- **After the end** one page says so, and that the key is deleted. Closing it closes the tab.

## On Android

![The question, the page before joining, the call 5 minutes before the end, and afterwards](android-guest.png)

![Making a pass, the pass, a guest in the call, and the menu of a guest](android-guest-member.png)

- **Mute, deafen and leave** stay in view on each page that is opened from the call. A guest has no arrow back, because there is nothing behind the call.
- **"Share…"** opens Android's own list, for sending the link.
- **On a locked phone** the ongoing notice of the call says "You are in a call", without names, and has "Mute" and "Leave".

## Keyboard and screen reader

- **The two kinds of invite** are one group of radio buttons. The arrow keys move between them, and what is below changes without moving the focus.
- **A guest's name** is read as "Lou, guest of Ann, muted". The mark is part of the name for a screen reader, and never only a picture.
- **Spoken once:** "Lou came in, guest of Ann", "Your pass ends in 5 minutes", "one minute", and the end. The seconds are not.
- **The end** moves the focus to the heading of the page that takes the call's place.

## What it needs

| From | What |
| --- | --- |
| The server | The pass: making it, ending it, and the list of open ones with maker, channel, end and uses left |
| | Which guests came with one pass, for the questions before ending it |
| | Before joining: what the [design](../guests.md#joining) lists, whether guests may speak, and separate answers for no member there, no room and a name in use |
| | Also before joining: whether someone records now, without the name, and when that changes |
| | For guests: the end of the pass, that no member is left, and that they can't speak just now, without the reason |
| | For members: whose guest it is and until when, wherever people of a call are listed |
| | When a pass is made: which people in the call have an app from before guests, and whether guests are turned off |
| The app | The clock for 5 minutes, one minute and the end, from the time that the server gave |
| | Deleting the key at the end, or at the next start |

## In the other interfaces

The mark comes from the one list of signs that all interfaces share. Making a pass and joining are pages of their own, in the colors of the chosen interface. A
guest always gets the normal view, because the other interfaces are built around channels. The command line gets `/guest`.

## Beyond the design

1. **Whoever may manage invites sees and ends all open passes.** The design names only what ends a pass by itself.
2. **"In 4 hours"** is the first choice for the end.
3. **The last minute** counts down, after the note at 5 minutes.
4. **Going back** after a crash is offered while the pass runs. Closing Null9 counts as leaving.
5. **Whoever ended the pass** isn't named to the guest.
6. **A recording that runs** is said before joining, and not only that one is possible.
