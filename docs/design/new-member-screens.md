# Checks for new members

**Status:** Built for [#520](https://github.com/Sinoffate/null9/issues/520), part of the
[moderation tools](../plans/moderation.md) that the project owner approved on 2026-12-30. The app shows it to people who
try what is new, until 0.5.0. Where the app differs from the pictures is [at the end](#what-the-app-does-otherwise).

The rules from [moderation screens](moderation-screens.md) hold here too. Names in the pictures are examples.

## Turning them on

![The three checks on the page "Welcome"](desktop-newcomers.png)

They stand first on the page ["Welcome"](tasks-and-newcomers-screens.md#welcome-page) of the server's settings. All three are off at first, and each works without the others.

| Check | What happens |
| --- | --- |
| Rules to accept | They read the rules before anything else. Up to 4,000 characters of plain text |
| A moderator lets them in | They see no channel, no list of people and no call until someone lets them in. One question can be asked |
| Wait before writing | They can read at once. Writing, reactions and calls wait for 5, 10 or 30 minutes, 1 hour or 1 day |

- **They count for people who join from now on.** Nobody who is already there has to do anything.
- **Changed rules** count for new people too. Whoever wants the others to read them uses the message of the day.
- **Turning a check off** lets in those who wait only for that one. The app asks first and says how many that is, for people who may let others in.
- **The line under the question** is always there: don't ask for an age, a real name or anything private.
- **Who may:** the same permission as for the rest of the page "Welcome". Letting people in is a permission of its own.

## Joining

![The rules, asking to join, waiting, being refused, and the time before writing](android-newcomers-joining.png)

On a computer, the same pages stand in the middle of the window, where the channels would be. The server has its tab from the moment that
someone asks, so that they find it again.

1. **The rules,** with "I accept the rules" and "Don't join". The button can be pressed at once, because a forced wait makes nobody read.
   The menu of the server has the rules again later.
2. **"A moderator has to let you in"** says what the moderators will see: the name, the picture, whose invite it is and the answer.
   The answer is up to 300 characters, and can stay empty.
3. **Waiting.** The page says when the request is deleted, and has "Take the request back". Being let in comes as a notification.
4. **Not let in.** No reason and no name. They can ask again after 7 days. Someone who was banned reads the same as anyone with a ban does today, and no date.
5. **The time before writing** stands where the message box would be, and counts in minutes. A voice channel says the same in place of "Join".
   So do the other interfaces and the voice widget on Android.

- **Until they are in,** the page shows nothing about the server but its name, its picture and the rules. It doesn't say how many people wait.
- **The invite is used up** when they ask, not when they are let in. Otherwise one invite for one person could bring many requests.
- **The welcome page** and the message of the day come after all of this.
- **In a lockdown,** nobody can ask and nobody can be let in. Requests stay, and their time stands still.
- **An older app** shows a sentence in place of the server: "A moderator has to let you in first. Try again later." or "This server has rules to accept. Update Null9 to join."
- **[Guests](guest-screens.md)** are not asked, because whoever gave the pass vouches for them.

## Letting people in

![People who wait, with whose invite they have and their answer](desktop-newcomers-waiting.png)

- **"Waiting to join"** is a tab of "People", only for people who may let others in, and only while the check is on or someone still waits. "Members" and "Banned" become tabs beside it.
- **The number** stands in yellow on the tab and beside "Manage people" above the channels. While "Moderation" is closed, its heading has the sum with
  the new reports. A screen reader hears both: "2 new reports, 2 waiting to join".
- **Oldest first.** Whose invite it is helps most, so it stands beside the name. Someone who may not see all invites reads only "With an invite".
- **One notification,** "Someone wants to join nullHybrid", without a name. More requests within the hour add nothing.
- **If two people decide at once,** the second reads what the first one did.

![Refusing someone](desktop-newcomers-refuse.png)

- **"Refuse and ban"** is there only for people who may ban.
- **The log** says who was let in or refused, and by whom. The answer to the question isn't in it.

![Letting people in, the settings, and an invite that skips the waiting, on Android](android-newcomers.png)

- **"Let them straight in"** is in the window for an invite, only for people who may let others in, and only while the check is on. It is off at first. The invite
  then says so in the list of invites. If whoever made it loses the permission, the invite asks again like any other.

## How long it stays

| What | Until |
| --- | --- |
| A request and its answer | It is decided or taken back, or 14 days |
| That someone was refused, without the answer | 7 days |
| That someone accepted the rules, and when | They leave the server |
| All of it | The account is deleted |

## Keyboard and screen reader

- Each page for joining starts with the focus on its heading. The rules can be scrolled with the keyboard, and are read as a list of paragraphs.
- In "Waiting to join", each person is one entry, read with the invite and the answer. "Let in" and "Refuse…" name the person: "Let Priya in".
- After a decision, the focus goes to the next person, or to the tab when nobody is left.
- The time before writing is read once, and "You can write now" when it is over.

## In the other interfaces

The pages for joining open in the normal view, and so does the list. The time before writing stands where the interface has its box for
writing.

## What it needs

| Needs | From the server |
| --- | --- |
| What someone has to do before they are in | For each server, in the order above. Nothing else about the server |
| Accepting, asking, taking back | Refused with the newer state if something changed |
| Who waits | Only for people who may let others in, live |
| When someone can write | As seconds left, so a wrong clock does no harm |
| A reason of its own for each refusal | With a sentence that an older app can show |

## What Security decided

1. Someone who made an account only for this server and was refused keeps the account. The page then offers to delete it.
2. They can ask again after 7 days, and the page tells them the day.
3. 14 days for a request and 7 for a refusal stay.

## What the app does otherwise

- **No picture of the server** on the pages for joining, because servers have none yet. Its tab has an hourglass.
- **The number** in "Let 2 people in?" counts those who asked. Nobody counts people who only have rules left to accept, so turning the rules off says nothing about them.
- **A refusal that was closed** is remembered on that device. On another device it shows once more.
- **The widget on Android** is a still picture, so it can't count minutes. Pressing a channel there opens its page, which says how long it takes.
- **The pages and the list** open in the normal view from every interface. Its menu of servers has "Friday raids, you are not in yet".
