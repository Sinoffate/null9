# Screens for easier starts and a server that goes on

**Status:** Proposals for [#961](https://github.com/Sinoffate/null9/issues/961). The project owner agreed to [the
features](../plans/newcomers-and-stepping-in.md) on 2027-01-01 and has not seen the screens yet. The plan counts for what happens behind
them. What the screens added is listed under [beyond the plan](#beyond-the-plan).

| Feature | Issue |
| --- | --- |
| [Check my setup](#check-my-setup) | [#962](https://github.com/Sinoffate/null9/issues/962) |
| [Ready-made servers](#ready-made-servers) | [#970](https://github.com/Sinoffate/null9/issues/970) |
| [See it like this](#see-it-like-this) | [#964](https://github.com/Sinoffate/null9/issues/964) |
| [Works in the home network](#works-in-the-home-network) | [#1120](https://github.com/Sinoffate/null9/issues/1120), then Android in [#1121](https://github.com/Sinoffate/null9/issues/1121) and without a press in [#1122](https://github.com/Sinoffate/null9/issues/1122) |

The screens for a stand-in have [their own page](stand-in-screens.md). The rules from [main screens](main-screens.md) hold here too. Names,
addresses and numbers in the pictures are examples.

## Where to find them

The places follow [the map of the app](where-things-go.md).

| What | Where | Who |
| --- | --- | --- |
| Check my setup | "How people reach it" on the page "Health" in the settings of a server | Accounts that can host |
| Works in the home network | The same part of "Health" | Accounts that can host |
| Ready-made servers | "Make a server" in the plus menu at the top | Accounts that may make servers |
| See it like this | Beside "Save" on the page of a role, and in the permissions of a channel or group | `explain_access`, for roles below one's own. With unsaved changes, also the right to make them |

"Check my setup" isn't behind the switch for what comes after 0.5.0, because new hosts need it now. The others are.

## Check my setup

![The check runs](desktop-setup-running.png)

- **Seven lines,** always in this order: the address, the certificate, messages and live news, voice on 7882 (UDP), voice on 7881 (TCP), finding
  one's own address on 3478 (UDP), and the upload. Each waits, checks, and then has its result.
- **Five results** in words: "Fine", "Worth a look", "Broken", "Not known" and, while it goes on, "Checking". Each has its own sign.
- **"Stop"** keeps what is done so far. Leaving the page stops it too.

![One port is missing in the router](desktop-setup-broken.png)

- **The top says what to do next,** in one or two sentences, for the worst line only. "Open the guide" leads to the place in the [guide](../self-hosting.md) for
  that line.
- **The line itself** says the same in short, with "How that works". The other lines stay as they are.

![Everything gets through](desktop-setup-fine.png)

- **When all is fine,** the yellow button is "Invite people", because that is the next step for a new host.

![The same check in the same house](desktop-setup-home.png)

- **In the same house,** the page says at the top that it can't tell about the router, and how to do it: open Null9 on a phone, turn Wi-Fi off, and come back to this page.
  The lines that depend on the router say "Not known", and never "Fine".
- **How the app knows:** the server says which address this connection comes from, and whether that is the address that its own name leads to. A
  private address counts as the same house too. The three lines for the ports are one line there. "Show the address as a code" is for the phone's camera. With Tailscale or another private network, the page says that the ports of the router don't matter.

![The check in all its states](desktop-setup-states.png)

What the app says about the ports for voice, seen from outside:

| 7882 (UDP) | 3478 (UDP) | 7881 (TCP) | What it says |
| --- | --- | --- | --- |
| Through | Any | Any | Voice works. A closed 3478 or 7881 is "Worth a look" |
| Closed | Through | Any | UDP gets out of this network, so the router is the likely reason. 7882 is "Broken" |
| Closed | Closed | Through | This network may block UDP. 7882 is "Worth a look": check again from another network before changing anything |
| Closed | Closed | Closed | "Nobody can talk from outside", with both ports to forward for voice |

- **If people are in calls,** it asks first, and "Leave out the upload" is the yellow button.
- **If someone else is in the test room,** the check ends and sends nothing more. That must not happen, so it asks to be told.
- **"Copy for help"** shows all of the text before it is copied: versions and results, without names, addresses or keys. An error is a word from a list of ours,
  and never the text that came from the network, because that can hold an address.
- **Too often in a row** has a pause. The server sets it, not the app.

![The check on Android, running, with one port missing, and in the same house](android-setup.png)

- **On a phone,** what is broken comes first in the list, and the buttons stand at the bottom. In the same house, it says to turn off Wi-Fi and that the check
  uses about 10 MB of mobile data. "Check anyway" tests what can be tested from there.

## Ready-made servers

![What the new server is for](desktop-ready-made.png)

- **Two questions:** the name, and what it is for. "Empty" is there like the other three, and makes what is made today.
- **No choice is set at first,** and "Next" says what is missing if it is pressed too early.

![What will be made](desktop-ready-made-look.png)

- **Everything stands in one window,** channels at the left and roles at the right. Each has a tick and "Rename".
- **The button counts:** "Make 6 channels and 3 roles". What is unticked isn't made.
- **Each role says in one sentence** what it can do, and in a second one what it can't.
- **A channel that only some can see** says who, below its name.

![Ready-made servers in all their states](desktop-ready-made-states.png)

- **If a role is unticked** that a channel is open for, the channel stays closed for the others, and says who sees it now. It never opens for everyone by itself.
- **All or nothing:** if it fails, nothing was made, and every choice is still there.
- **Afterwards** it offers an invite, with the role that new people get. "Member" is chosen, never one that can do more.

## See it like this

![The app as a visitor would see it](desktop-see-as-role.png)

- **The yellow line on top** says as whom one looks, and whether the changes are saved. "Back" is always at its right end, and Escape does the same.
- **The list of channels** is the one that the role would see. A channel that it would newly see is marked "New" with a plus. One that it would lose
  has "Gone" and a line through its name, and stays in the list so that one notices.
- **An open channel** shows which buttons are there, without messages.
- **Channels that you can't see yourself** are missing, and the line below the list always says so.
- **Nothing else can be pressed.** The top bar does nothing until "Back", and in place of the message box there is a line that says whether the role could write.

![See it like this in all its states](desktop-see-as-role-states.png)

- **Several roles** can be ticked from the name in the yellow line. Roles at or above one's own are missing there.
- **A call that needs an answer** ends it, and the page with the changes is there again afterwards.
- **If someone else changed the permissions** in the meantime, it says so without a name, and loads again only after a press.
- **"Preview as Visitor"** goes once the server has this, and stays on an older one. With it goes "As if held only in one place" for roles.
- **"The whole server"** is the first row of the list. It has what counts nowhere in particular, such as removing people.
- **"Changed"** marks a channel that the role sees before and after, where it can do something else with the changes.

## Works in the home network

![The internet is gone, and the server still answers](desktop-home-network.png)

- **One line** says that it goes on without internet, and what that means. "Got it" closes it until the next time.
- **"What doesn't work"** opens a list. Each of these things also says so once where it is used, and waits for nothing.

![Working without internet in all its states](desktop-home-network-states.png)

- **The question before it is turned on** asks for the address and the port at home, and says that members will learn the address. That is the whole price of it, so it isn't
  hidden behind a link. "Port" starts at 443.
- **With a [spare server](spare-server-screens.md)** the switch is dimmed, and the reason stands there. The page of the spare server says the same.
- **Turning it off** lets the apps forget the address the next time they connect.
- **When nothing answers,** the app asks "Is its machine in this network?" first. It tries the address only after "I'm at home" or "Look there", because in another network the
  same address can belong to another device.
- **"Type its address"** is for a LAN party, where the machine has a new address. It is there for members too, also if the host never turned this on.
- **"That was not nullHybrid"** has no button that goes on. There is no "connect anyway" anywhere. It says that Null9 didn't sign in there, and not that nothing was sent,
  because the other device learns the name of the server.
- **The end of the certificate** stands below the switch, and comes as a notice to whoever hosts when it is near.

![Making a server, looking as a role, and working without internet on Android](android-starts.png)

- **On a phone,** the roles of a ready-made server are on their own page behind "Roles, 3", and the button is "Make it". While looking as a role, the yellow line stays at the top of each page, and the
  system's back gesture leads to the list first and then out.

## During a call

None of these windows opens by itself, and the call panel isn't dimmed beside them. The check doesn't touch the call that one is in. It says before the upload
that the call can stutter. The line about the home network stands above the channels, and a call that goes on isn't interrupted by it.

## Keyboard and screen reader

- **The check** reads out each result once as it comes, in one sentence: "Voice and video, port 7882, broken". At the end, the focus goes to the sentence at the top only
  if it is still on "Stop".
- **The lists of channels and roles** are ticks with a name. F2 renames, as elsewhere.
- **Looking as a role** starts on "Back". "New" and "Gone" are read with the name of the channel. Ctrl+K and the other hotkeys that open something rest. Those for the call go on, such as mute, leave and stop sharing.
- **The notices** take no focus. A screen reader reads each once, and F6 goes to it.
- **Signs and words** carry the meaning, never color alone.

## What they need

| Feature | From the server |
| --- | --- |
| Check my setup | The [room for tests](https://github.com/Sinoffate/null9/pull/861), 10 MB to measure with and a limit for it, the address that the connection comes from, and whether the server's own name leads there. Only for accounts that can host |
| Ready-made servers | Only `ready_made` as where things come from. It uses [moving in](../server-api.md#moving-in) |
| See it like this | The [trial run](https://github.com/Sinoffate/null9/pull/1061) of a change with `see_as`, and the preview with `role_ids` |
| Home network | The address and port, for members while it is on, and that there is no spare server |

## In the other interfaces

All four open in the normal view, as settings do. The line about the home network comes through the shared notices above the interface.

## Beyond the plan

1. **What the ports say together:** the table that tells the router from the network.
2. **The upload can be left out** while people are in calls.
3. **"Invite people"** is the button after a check without trouble, and an invite is offered after a server was made.
4. **A channel whose role was unticked** stays closed.
5. **Channels that a role would lose** stay in the list with "Gone".
6. **Escape** ends looking as a role.
7. **"The whole server" and "Changed"** in the list of a role, which came while it was built. Without them, some changes would show nowhere.
