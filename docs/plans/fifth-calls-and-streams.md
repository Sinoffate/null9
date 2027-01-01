# Four more for calls, streams and the phone

Four features that the project owner picked from a list on 1 January 2027, after the ones in
[the fourth plan](fourth-calls-and-streams.md).
**The owner agreed to this plan on 1 January 2027. Nothing of it is built yet.** The sizes and the
[rules for all of them](calls-and-streams.md#rules-for-all-of-them) are the same as there.

| Joins the group | Feature | Size | Needs first |
| --- | --- | --- | --- |
| **Phone and couch** | [Make way for a phone call](#make-way-for-a-phone-call) | Small | [Buttons on your headset](third-calls-and-streams.md#buttons-on-your-headset) |
| | [Keep the call when your network changes](#keep-the-call-when-your-network-changes) | Medium | Measuring what happens today |
| | [Use it with one hand](#use-it-with-one-hand) | Small | A drawing |
| **Livelier streams** | [How the stream went](#how-the-stream-went) | Small | |

## Make way for a phone call

- **What it does:** when the phone rings, Null9 mutes the person and goes quiet at once. When the phone is free again, they hear the call again.
  Today Null9 does nothing of its own when the phone rings.
- **The microphone stays closed afterwards,** and the call says "You are muted since your phone rang", with "Unmute" beside it. Nothing in Null9 opens a microphone
  by itself, and right after a phone call a person may still talk to somebody in the room.
- **Someone who wants it open again by itself** can turn that on. The switch is off at first. It opens only a microphone that the phone call
  closed, and never one that was closed before or by a moderator. When the app isn't sure, it stays closed. The text beside the switch says so.
- **The call goes on.** Nobody has to join again, and the place in a full channel stays.
- **Others see the usual signs** for muted and deafened. They aren't told that it was the phone.
- **The person's own camera goes off and their shared screen pauses,** until they turn them on again. The phone may show who is calling. Android says that it rings only once it does, so the
  first moment can still be seen. The app says so where a share starts.
- **No new permission.** Android tells every app that the phone rings or is in use, but not who calls. Null9 doesn't ask for that, keeps nothing of it, and doesn't tell the server.
- **If the sound was on headphones,** it comes back there.
- **It is on at first,** and can be turned off.
- **Done when:** on two phones from different makers, no sound of the person is sent from half a second after the ringing starts, the call is heard again within two seconds after hanging up,
  and a test shows that the microphone stays closed unless the switch is on.
- **Left out:** calls in other apps, which Android doesn't tell apart from our own, and a computer that rings.
- **A phone that rings silently** may count only once the person answers, because Android may not say it before.

## Keep the call when your network changes

- **What it does:** someone walks out of the door, and the call moves from Wi-Fi to mobile data with hardly a gap, and back again at home. The same goes for a laptop that loses its cable.
- **This is the open half of [#11](https://github.com/Sinoffate/null9/issues/11),** which asks for calls that survive short cuts and such a move.
- **What happens today:** the library for calls hears of the change, but does nothing with it until its old connection fails. How long the gap is, nobody has measured yet.
- **First we measure:** real phones and the test network, both ways, with and without a moment without any network, for a call, a watched stream and a whisper.
- **Then Null9 acts at once.** As soon as the system names the new network, each connection moves there: the call, streams, whispers and the one for messages. Voice goes first.
- **The same call and the same keys.** The person stays in the encryption group, so the others hear no one leave and come back. If the keys did change meanwhile, the app waits for
  the new ones, as after any cut. Until then it sends nothing.
- **On mobile data,** cameras follow the choice that exists for that. A watched stream takes its [small size](https://github.com/Sinoffate/null9/issues/712) once there is one.
- **The person sees** "Changing networks" in the place of the ping, and nothing else.
- **If the server can only be reached at home,** the call can't come along. Then Null9 says so, and doesn't only say that the connection was lost.
- **The server learns** the new network address, as it does today when somebody joins again. Nothing new is logged.
- **Done when:** with both networks there, the gap in the voice is at most one second in nine of ten moves, both ways. After a moment with no network at all, the voice is back within
  five seconds of the new one. Nobody hears the sounds for leaving and joining.
- **Left out:** sending over both networks at once, which costs data and battery, choosing the network for the phone, and private calls that go straight between two devices.

## Use it with one hand

- **What it does:** a setting on a phone, "Left thumb" or "Right thumb". The buttons of a call then stand in the lower corner on that side.
- **What moves:** mute, deafen, the talk button, "More" and leave. What they open comes up from the bottom, on the same side.
- **"Mute" is closest to the thumb, and "Leave" the farthest,** with a gap, so that nobody hangs up by mistake.
- **The buttons get no smaller,** and stay in view on every page opened from the call, also above the keyboard.
- **The place stays the same** until the person changes the setting. Buttons never move by themselves, for example when the phone tilts.
- **It is off at first.** The setting is on the page "Look", under "Arrange the app", and holds for this phone only.
- **With large text or a screen reader** everything stays reachable, and the order in which it is read doesn't change.
- **Done when:** on a phone of 360 by 640 and on a large one, all buttons of a call are in the lower half on the chosen side, each at least 48 by 48, and someone tried it with each hand.
- **Left out:** tablets, a phone held sideways, the other interfaces, which have their own places for the buttons, and moving pages other than the call.

## How the stream went

- **What it does:** after a stream, the person who streamed sees how long it ran, how many people watched at most and in all, and whether the picture stayed smooth.
- **Only they see it.** The app counts on their own device, from what it already shows during the stream. Nothing goes to the server, and no one else can ask for it.
- **Numbers, no names.** It never says who watched, for how long, or who left when. The page says that viewers aren't listed.
- **Smooth or not, in words:** "Smooth for 58 of 60 minutes. From 21:14, your connection was too slow for two minutes." If it was the computer, it says that, and what helps.
- **What it can't know:** how the picture looked at the viewers'. The page says that it tells only about the way from this device to the server.
- **It doesn't pop up.** Where the running stream was, a line says "Your stream ended. See how it went."
- **The last ten stay on the device,** and can be deleted there. Signing out deletes them.
- **Under Wayland,** Null9 has [no numbers about the picture yet](../design/main-screens.md). Until it does, the page leaves that part out there and says so.
- **A stream from OBS** has only the length and the viewers, and only while Null9 is open, because the picture doesn't go through Null9.
- **Done when:** in a test with a made-up slow connection, the page names the right minutes and the right reason, the numbers fit a list kept by hand, and nothing about it is in the
  app's requests or its logs.
- **Left out:** comparing streams, a picture to post, shares in a call, and telling the group.

## In which order

- **At once:** how the stream went, and measuring the change of networks.
- **After the [headset buttons](https://github.com/Sinoffate/null9/pull/916):** making way for a phone call, because that work already knows when the phone is busy.
- **After its drawing:** using it with one hand.
- **After the measurements:** the move between networks. It changes `app/lib/call/`, which merges one at a time, as before.

**Open issues:** the drawings ([#951](https://github.com/Sinoffate/null9/issues/951)), the phone call ([#952](https://github.com/Sinoffate/null9/issues/952)), changing networks ([#953](https://github.com/Sinoffate/null9/issues/953)), how a
stream went ([#954](https://github.com/Sinoffate/null9/issues/954)) and one hand ([#955](https://github.com/Sinoffate/null9/issues/955)).

## What needs an answer first

`security-engineer` has agreed to the switch for the microphone ([#952](https://github.com/Sinoffate/null9/issues/952)) and to keeping the keys in another network ([#953](https://github.com/Sinoffate/null9/issues/953)). The conditions are in the texts above.

From `ux-engineer`: drawings of the call with one hand, the sentence after a phone call and the page after a stream.

Not known yet: **nothing was tried.** The facts about our own code and the library for calls come from reading them on 1 January 2027.
