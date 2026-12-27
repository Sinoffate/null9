# Screens for encryption and verifying people

**Status:** Proposals for release 0.3.0
([#214](https://github.com/Sinoffate/null9/issues/214)). The project owner asked for the
checks to run in the background, with a status when someone connects to voice and an
error if something goes wrong. They have not seen these screens yet.

What the app checks, and when it warns, is decided in [call keys](../call-keys.md). This
page says how it looks. The rules from [main screens](main-screens.md) hold here too.

- **The app checks encryption by itself,** when someone joins and for as long as they stay.
  Nobody has to do anything for it.
- **Comparing codes is optional.** The app never asks for it in a normal call. It is one
  press away, because it is the only thing that shows a dishonest server putting someone
  else behind a name.
- **The app never says more than it checked.** "Encrypted" does not mean "verified", and
  nothing becomes verified by itself.

## Status of the call

![Joining a call while the app checks encryption](desktop-status-joining.png)

![The same on Android](android-status-joining.png)

One sign in the call panel, from the moment someone presses a voice channel. The first
line that fits wins:

| When | Sign | Words |
| --- | --- | --- |
| Joining, until there are keys and encryption is attached | Turning ring | "Checking encryption" |
| The connection or the keys are lost, and the app is getting them back | Yellow triangle | "Reconnecting" |
| Someone's sound or share has not passed the check for 5 seconds | Coral triangle | "Problem with Tess's sound", or "Problem with 2 people" |
| Someone's sound or share is still being checked | Turning ring | "Checking encryption" |
| No sound came yet from someone who is not muted, for example because their microphone does not work | Lock, muted | "Waiting for sound" |
| The keys are there, but nobody sends anything that could prove the rest, for example alone in a call | Lock, muted | "Ready to encrypt" |
| Every check passes | Lock | "Encrypted" |

- While joining, the microphone is closed and nothing is played. Mute and deafen already
  work, Share is disabled, and "Cancel" stands in the place of "Leave".
- The large message goes away as soon as the check is done. The sign stays.
- A screen reader reads out "Encrypted" once after joining, and every problem.
- Someone new joining does not turn the whole sign back, unless their sound arrives before
  it is checked.
- Someone without sound is no problem with the encryption, so they never get the coral
  triangle. In the channel they show "No sound from them yet", and on their own device "Your
  microphone gives no sound".
- With reduced motion, the ring stands still.

## What "Encrypted" means

![What the app checked by itself, and everyone in the call](desktop-status-encrypted.png)

![The same on Android](android-status-encrypted.png)

Pressing the sign opens this window. In any other state, the title is the words of the
sign, and only the checks that pass now have a tick.

While the app waits for sound, the first line says whose: "No sound has come yet from Tess, so Null9
can't check it. It does so as soon as they talk." More than one are "2 people". For this
device it is "Your microphone gives no sound, so there is nothing to check yet."

| What the app knows of a device | Sign in the window | Words | In the list of channels |
| --- | --- | --- | --- |
| `verified` | Shield with a tick | "Verified" | The same sign |
| `notVerified` | Dashed shield, muted | "Code not compared" | No sign |
| `newDevice` | Circle with "!", muted | "On a new device. Code not compared" | No sign |
| `otherDevice` | Coral triangle | "Not the device you verified" | The same sign |
| `sameName` | Coral triangle | "May not be Tess" | The same sign |
| `removed` | Coral triangle | "You removed this device" | The same sign |
| `wrongPerson` | Coral triangle | "This device was verified as Dax" | The same sign |

- No sign in the list of channels means that nothing was found and no code was compared.
  The window always says so in words.
- There is no count of verified people, because it would make a normal call look
  unfinished.
- Every device has its own row, as before. Warnings come first.
- Someone verified under another name shows both: "Verified as Vee, now called Vee K".
- Someone the server lists, but who has no device in the call's encryption, shows
  "Connecting" in the muted color.
- A new device of someone not verified gives a short message, "Orrin joined on a new
  device", without a button. It goes away by itself after 10 seconds. If they were in the
  call first, it says "Orrin is on a new device".
- "Compare one code for the whole call" opens the call code from main screens. It counts
  for this call only, and never makes anyone verified.

## When something goes wrong

Each error says what happened, whether anyone could hear the person, and what to do.

![An error because encryption could not be set up](desktop-status-not-joined.png)

![An error because encryption stopped during the call](desktop-status-stopped.png)

![An error about the sound of one person](desktop-status-one-person.png)

| What happened | It says | It offers |
| --- | --- | --- |
| No keys, or encryption could not be attached, while joining | "You did not join the call", as in the picture | Try again |
| Encryption of what this device sends stopped | "Null9 took you out of the call", as in the picture | Join again |
| The server passed on something that an honest one refuses (`brokenRule`) | "Null9 took you out of the call. The server broke a rule that keeps calls private. Nobody can hear or see you. Tell the person who runs it before you join again." | Join again |
| One person's sound or share has not passed the check for 5 seconds | "You can't hear Tess", or "You can't see Tess's screen", as in the picture | Close |
| The sound or share of this person has not passed the check for 5 seconds | "The others can't hear you", or "The others can't see your screen" | Close, and "Join again" for the sound |
| Keys were lost and are being agreed on again | "Reconnecting", as on [main screens](main-screens.md) | Nothing to press |

- There is never a way to go on without encryption.
- An error stays until the person acts on it or closes it. The one about a single person
  also goes away when their sound passes the check.
- It shows above whatever is open, also a text channel. If the window is not in front, the
  app sends a desktop or Android notification, "Null9 took you out of the call", without
  the name of the channel or of anyone in it. Below that it says "Open Null9 to see why."
  It ignores Null9's own do not disturb, because the person thinks that they are still in
  the call. It follows the system's.
- A screen reader reads errors out at once. They do not move the focus.
- Other reasons for a call to end, such as a full channel, keep their own words and never
  mention encryption.

## Comparing a code with one person

![Comparing the twelve groups of a person code](desktop-verify-code.png)

![The same on Android](android-verify-code.png)

"Compare codes" opens it, from the window above or from the person's menu.

- The name, the username and the code are what `checkOf` gave. "Codes match" passes exactly
  that to `confirm`.
- A screen reader reads the code digit by digit, with its twelve groups as separate stops.
- "Codes match" is disabled for the first second after a code appears. Otherwise a double
  click on "Compare codes" or "Show the new code" could confirm a code that nobody read.
- The window opens over the one with everyone in the call, which is hidden meanwhile and
  comes back afterwards. So several people can be compared with one after another.
- After "Codes match", the window says "This device of Tess's is verified. Tess has to
  confirm too, for their app to know you." Focus goes to "Done".
- Without a username or a code, for example while reconnecting, "Compare codes" is disabled and
  says "Not possible right now".

![The code changed, so the comparison starts again](desktop-verify-again.png)

- **As soon as anything that `checkOf` gave changes,** the code and both answers go away,
  and this message takes their place. The new code shows only after "Show the new code".
  Otherwise someone about to press "Codes match" could confirm a code that they never
  compared.
- The message gives the reason if the app can tell: "Someone joined", "Someone left", or
  "The server now calls this person Tessa". For anything else, such as the hourly change,
  it says "Something changed".
- The same message appears if `confirm` answers no.
- If the person leaves, it says "Tess left the call. Nothing was saved", with "Close".

![What to do when the codes differ](desktop-verify-differ.png)

- "Codes differ" saves nothing. The window goes back to "Code not compared", or to the
  warning that was there.

## Warnings about someone verified before

The app checks these by itself, as soon as someone connects and whenever a device joins.
Only people who compared a code before can get one.

![The four warnings, most serious first](desktop-verify-warnings.png)

- The picture shows all four to give their words. In a call, only the most serious one is
  open, with "and 2 more" that opens the window.
- `wrongPerson` comes first, then `removed`, `otherDevice` and `sameName`.
- Closing a message leaves the sign on the person and on the call. It comes back in the
  next call.
- While one is open, "Check who is here" stands beside "Encrypted", in coral. It opens the
  same window. It stays until the device leaves or the codes are compared.
- Each is read out once by a screen reader, and does not move the focus.
- On Android they stand above the list of people in the call.

![Looking closer at one warning](desktop-verify-closer.png)

"Look closer" explains one warning:

| Warning | It says | It offers |
| --- | --- | --- |
| `otherDevice` | As in the picture, with the day of the last verification. The harmless reason is "Vee signed out and in again, has a new device, or uses more than one" | Compare codes |
| `sameName` | "You verified a Tess with the username tess.l. This is tess_l, another account." | Compare codes |
| `removed` | "You removed this device from your verified people." | Compare codes |
| `wrongPerson` | "You verified this device as Dax. Only one of the two can be right. Ask Dax some other way." | Nothing to verify |

## Verified people

![Everyone this person verified, with a Remove button for each device](desktop-verified-people.png)

![Removing one device](desktop-verified-remove.png)

A page in the settings, also outside a call.

- One entry for each person, by name, with one line for each device. The app does not know
  what kind of device it is, so the day tells them apart.
- The question before removing a device says that it "no longer shows as verified, and Null9
  warns you if it comes back".
- If the key store refuses to remove everyone, the page says so and keeps showing the list.
- "Remove everyone" asks first, too. It says that this also forgets which devices were
  seen or removed, so no warning comes for them.
- With nobody on it, the page says "Nobody yet. In a call, press Encrypted, then Compare
  codes."
- **Trouble with the system's key store** shows as a message at the top of this page as
  well as where it happened. If the list can't be read, the page says so and never says
  "Nobody yet".

## A list from another account

![The question whether to keep a list that another account left](desktop-verified-left.png)

- It comes after signing in, once nothing else is open, and never during a call that is
  being joined. Several lists are asked about one after another.
- "Ask me later", Esc and closing the window change nothing. It asks again at the next
  sign-in.
- It never shows who is on the list. If the list has only seen or removed devices, it says
  "a list of devices it met in calls" instead of a number.
- "Delete the list" is not the button that Enter presses. On Android, "Keep the list" is
  first and "Delete the list" last, each as wide as the window.
- A list that was kept can be deleted later: the last line of the "Verified people" page is
  "1 list from another account is kept on this device", with "Delete". `kept` has
  these lists.
- After "The server says that this account was deleted", the next sign-in asks this
  question. The message itself does not.
