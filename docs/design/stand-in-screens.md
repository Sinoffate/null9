# Screens for a stand-in

**Status:** Proposals for [#961](https://github.com/Sinoffate/null9/issues/961). The project owner agreed to [the
feature](../plans/newcomers-and-stepping-in.md#someone-who-can-step-in) on 2027-01-01 and has not seen the screens yet. What happens
behind them is set in [stepping in for an owner who is away](../stepping-in.md), which counts over this page. What the screens added is
listed under [beyond the design](#beyond-the-design). They are for [#1004](https://github.com/Sinoffate/null9/issues/1004).

The rules from [main screens](main-screens.md) hold here too. Names and numbers in the pictures are examples: Ann owns nullHybrid, and
Mako is the stand-in.

## Where to find them

The places follow [the map of the app](where-things-go.md).

| What | Where | Who |
| --- | --- | --- |
| Picking, changing and ending | "If you are away", at the end of the page "Server" in the settings | The owner |
| Being the stand-in, stepping in | "Stand-in" in the menu of the server's tab | The stand-in, and whoever was asked |
| Taking the server back | "Take the server back…" in the same menu, for 30 days | The old owner |
| Everything that is news | The notice at the top of the window, and a notification | Whoever it concerns |
| The page to print | "If you can't look after it", at the end of "Health" | Accounts that can host |

- **The menu of the server's tab** opens with a right click or a long press. It is there for everyone, whatever their roles are. Most stand-ins and old
  owners can't open the settings of the server.
- **Without a part in it,** nothing of this shows, apart from the one line after a change of owner. The same holds on a server without `has_stand_ins`.

## Picking a stand-in

![The owner picks a stand-in](desktop-stand-in-pick.png)

- **"Mako will be able to read every channel"** stands on the page before anything is asked. It can't be closed or folded away.
- **60 days** is chosen at first, the middle one.
- **Devices that can't tell yet** that the owner is there are listed by name, one line for each. Without any, the note is missing.
- **The list "Who"** has members only, with a search. Guests and visitors from a linked server aren't in it.

![Picking a stand-in in all its states](desktop-stand-in-states.png)

- **No count is shown.** The owner looks at this page, so the count is zero at that moment. A number that is always the same would only confuse.
- **"Pick someone else…"** keeps the old stand-in until the new question is sent, and the page says so there: "Mako stops being the stand-in when you ask".
- **Enter in a field** of the window asks nobody. The button has to be pressed.
- **An account that is tied to an own login service** has "Confirm in the browser" in place of the password, as in [taking over with a
  spare](spare-server-screens.md#taking-over). A security key asks when the button is pressed.

## Being the stand-in

![What the stand-in reads before saying yes](desktop-stand-in-asked.png)

- **"Later"** closes the notice on this device. The question stays in the menu of the tab until it ends.
- **How many days Ann chose** isn't shown, because the server doesn't say it to the stand-in. The text names the three that are possible.
- **The machine is not part of it,** and the window says so. Otherwise someone could think that they have to keep it running.

![What the stand-in sees in all its states](desktop-stand-in-part-states.png)

- **While it waits,** the window gives no number and no date, and doesn't say that there is one. "Step in…" is missing, not dimmed.
- **"Stop being the stand-in"** asks no question. Ann can ask again.
- **When the time is over,** the stand-in gets a notice once, "You can step in for Ann", with "Look at it", the next time the app is open.
- **Three things can hold it up at the end:** the second step is off, a timeout, or no device that is signed in. The window says which of the first two it is.

## When the owner comes back

![The owner opens Null9 while the stand-in steps in](desktop-stand-in-owner-back.png)

- **Nothing has to be pressed.** The first click or key stops it, wherever it lands, and the line says so afterwards.
- **If "I'm here" can't be sent,** the line stays at "Mako gets nullHybrid in 5 days" and adds "Waits for the connection". It never says "You are back"
  before the server has answered.
- **"Look at it"** opens "If you are away".

![The notices for each side](desktop-stand-in-notices.png)

- **The question after a restored backup** comes once. Closing the app without an answer leaves it there for the next time.
- **Administrators** have no button that stops it. "What is this?" says what to do if the account of the stand-in was stolen.
- **No notice says** when the owner was last there.

## Taking it back

![The old owner takes the server back](desktop-stand-in-take-back.png)

- **"Later"** closes the notice until the next day, on all days of the 30. The entry in the menu stays.
- **It is yellow,** because it waits for this person and ends by itself.

![The 30 days afterwards, for both sides](desktop-stand-in-back-states.png)

- **What the new owner can't do yet** is dimmed, with the reason and the days that are left. The server refuses it all the same.
- **"Give it back to Ann…"** is the same as "Hand over" today, with Ann chosen.
- **A yellow button for deleting the account** and not a red one, because the server isn't lost.

## The page to print

![The page to print for the host](desktop-letter-to-print.png)

- **Null9 fills in** the address, the names of the servers on this machine, the date and what it knows about the backups. The rest are lines to write on by
  hand. There are no fields to type into, so that nobody types a password here.
- **"Save the page to print…"** writes one page for the browser, where the person wants it, as [saving a channel](everyday-tool-screens.md) does. So the app needs no
  new library for printing.
- **It is black on white** in every theme, fits on one sheet of A4 or Letter, and has no pictures.
- **On a phone** the button is "Share the page…", with the same file.

![The page to print in its other states](desktop-letter-to-print-states.png)

## On Android

![Picking, being asked, the owner is back, taking it back, and notifications](android-stand-in.png)

- **Each window is a page,** and its buttons stay above the keyboard. In a call, the call panel stays below them.
- **The menu** opens with a long press on the server's name.
- **Notifications** also come during do not disturb. For the owner they come again each time `days_left` changes, and for the others once.
- **On a locked phone** they say "A server of yours needs you" and no more.
- **A press on a notification** opens the window that it is about. For the owner, that press is in the app, so it counts as being there.

## During a call

The notices stand above the channels and never cover the call panel. Beside a window the call panel isn't dimmed, as with every window. None of the windows
opens by itself. In streamer mode, the notices wait until the stream is over, apart from the owner's own two.

## Keyboard and screen reader

- **The notices** take no focus. A screen reader reads each once, and F6 goes to it.
- **The windows** start on their heading, then the text, then the fields. The yellow button is last. Escape closes them and changes nothing.
- **The three choices of days** are one group. The arrow keys move in it, and "60 days, chosen" is read out.
- **Dimmed entries** can be reached, and their reason is read with them.
- **Signs and words** carry the meaning, never color alone.

## What it needs

Everything comes from `GET /me/stand-ins`, `GET /me/sessions` and `owner_change`, as in [the interface](../server-api.md#a-stand-in-for-the-owner). Nothing new is asked of the server.

| The app remembers on the device | Why |
| --- | --- |
| Which notices were closed, by server and kind | Administrators and everyone else have no `is_news` |
| That this person was the stand-in | To say once that it has ended |

## In the other interfaces

The notices come through the shared ones above the interface. The windows and the pages open in the normal view, as all settings do. The command `/standin` opens the
window for whoever has a part in it.

## Beyond the design

1. **The menu of the server's tab** is the home for the stand-in and the old owner.
2. **The owner sees no count.**
3. **Administrators** get a window that says what to do if it looks wrong.
4. **The notice to take it back** comes again each day for 30 days.
5. **The page to print** is saved as a page for the browser, and stands on "Health".
6. **Streamer mode** holds back all but the owner's own notices.
