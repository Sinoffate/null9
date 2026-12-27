# Screens for verifying people

**Status:** Proposals for release 0.3.0
([#214](https://github.com/Sinoffate/null9/issues/214)). The project owner has not seen
them yet.

What counts as verified, and when the app warns, is decided in
[call keys](../call-keys.md). This page says how it looks. The rules from
[main screens](main-screens.md) hold here too.

## Signs

![The window with everyone in the call, each with their sign](desktop-verify-who.png)

![The same on Android](android-verify-who.png)

| What the app knows | Sign | Words |
| --- | --- | --- |
| `verified` | Shield with a tick | "Verified" |
| `notVerified` | Dashed shield, muted | "Not verified" |
| `newDevice` | Yellow circle with "!" | "On a new device" |
| `otherDevice` | Coral triangle | "Not the device you verified" |
| `sameName` | Coral triangle | "May not be Tess" |
| `removed` | Coral triangle | "You removed this device" |
| `wrongPerson` | Coral triangle | "This device was verified as Dax" |

- In the list of channels, the sign stands beside the name of everyone in the person's own
  call. A tooltip and the screen reader have the words. The window shows them in full.
- Nobody goes without a sign. An empty place would look as if all was well. Someone the
  server lists, but who has no device in the call's encryption, shows "Connecting" in the
  muted color.
- Every device has its own row, as before. The window sorts warnings first, then new
  devices, not verified, and verified last.
- Someone verified under another name shows both: "Verified as Vee, now called Vee K".

**One sign for the whole call** stands beside "Encrypted" and opens this window. The rest of
the call panel still opens the call, and a screen reader does that with the name of the
call. The first line that fits wins:

| When | It says |
| --- | --- |
| A device has one of the four warnings | "Check who is here", in coral with a triangle |
| Every other device is verified | "Everyone verified", with the shield |
| Every other device is verified or ticked in the call code | "Code compared", with a tick |
| Anything else | "2 of 3 verified" or "None of 2 verified", with the dashed shield |

- It counts devices. Comparing the call code never makes the count of verified go up.
- The call code keeps its window from main screens, reached by "Compare the call code".

## Comparing a code with one person

![Comparing the twelve groups of a person code](desktop-verify-code.png)

![The same on Android](android-verify-code.png)

"Verify" opens it, from this window or from the person's menu.

- The name, the username and the code are what `checkOf` gave. "Codes match" passes exactly
  that to `confirm`.
- A screen reader reads the code digit by digit, with its twelve groups as separate stops.
- "Codes match" is disabled for the first second after a code appears. Otherwise a double
  click on "Verify" or "Show the new code" could confirm a code that nobody read.
- The window opens over "Who is in this call", which is hidden meanwhile and comes back
  afterwards. So several people can be verified one after another.
- After "Codes match", the window says "This device of Tess's is verified. Tess has to
  confirm too, for their app to know you." Focus goes to "Done".
- Without a username or a code, for example while reconnecting, "Verify" is disabled and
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

- "Codes differ" saves nothing. It leaves the sign at "Not verified", or at the warning
  that was there.

## Warnings

![The four warnings, most serious first](desktop-verify-warnings.png)

- The picture shows all four to give their words. In a call, only the most serious one is
  open, with "and 2 more" that opens the window.
- Closing a message leaves the sign on the person and on the call. It comes back in the
  next call.
- A new device without a warning gets the yellow message: "Orrin is on a new device. Verify
  it to be sure that it is Orrin", with "Verify".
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
- With nobody on it, the page says "Nobody yet. In a call, open the sign beside Encrypted
  and press Verify."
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
