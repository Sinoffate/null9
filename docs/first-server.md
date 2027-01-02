# Set up your first server

This is the short way from nothing to a first call with friends, on a Linux machine of your own. The
commands and all the details are in [Run your own server](self-hosting.md).

Two things are called a server here. The **machine** runs Null9. On it, the app can hold
several **servers**, each with its own channels and people. Most groups need one.

## 1. Before you start

You need [these things](self-hosting.md#what-you-need):

- [ ] A Linux machine that stays on, at home or rented
- [ ] A public IPv4 address, and a domain name or free dynamic DNS name that points to it
- [ ] Docker, which [takes two commands](self-hosting.md#install-docker)
- [ ] The [five ports](self-hosting.md#what-you-need) open, and forwarded in your router if the machine is at home

With Unraid, or if the machine already has a web proxy, [start here](self-hosting.md#if-the-machine-already-has-a-web-proxy)
instead of step 2. Can't open ports? [Tailscale](self-hosting.md#reach-it-over-tailscale) works without.

## 2. Start it

Run the three commands under [Start it](self-hosting.md#start-it). `setup.sh` asks for a name and a contact,
which people see before they make an account. At the end it shows a **setup code**. Keep that to yourself.

Open your address in a browser, such as `https://voice.example.org`. Go on once it says "This is a Null9
server." If it doesn't, or to be sure, run `./check.sh` in the same folder. It [says what is wrong and what to
do](self-hosting.md#check-your-setup).

## 3. Make your own account

Do this right away, because the first account controls everything.

1. [Install the app](getting-started.md#1-install-the-app) on your own computer.
2. Enter your server's address, a username and a password, and press **Join server**.
3. The app sees that the server is new. Enter the setup code and the name that others see, and press
   **Make account**.

![Set up this server, with the setup code, a name, a username and a password](pictures/first-account.png)

## 4. Make a server and its channels

Under **Name of a new server**, type a name and press **Make server**. It comes with a voice channel, "Lounge",
and a text channel, "general". That is enough for a first evening.

For more, press **Make a channel** on the left. Everyone on the server sees a new channel, unless you change that under
**Advanced settings**.

## 5. Invite people

Choose how many people the invite works for and when it ends. Press **Make invite**, then **Copy invite**, and send it
to them.

![Your server is ready, with a new invite and the button Copy invite](pictures/server-ready.png)

- **Anyone who has the invite can join,** so don't post it in public.
- It works for 1 person unless you choose more.
- You can make more at any time with **Invite people** on the left.

Send this along, because they need the app first:

> Here is your invite to our Null9 server: (paste it here). This page shows how to install the app and join:
> <https://github.com/Sinoffate/null9/blob/main/docs/getting-started.md>

## 6. Try a call with someone outside your home

Turn off Wi-Fi on your phone, sign in to your server in the app there, and open its settings, "Health", "Check my setup". It names
[each port that isn't open](self-hosting.md#from-outside-in-the-app), the most common mistake. `./check.sh` can't see that, because the
router is in front of it.

Then press "Lounge", and ask a friend on another internet connection to do the same.

| What happens | What to look at |
| --- | --- |
| They can't reach the server at all | Ports 80 and 443, and whether the domain points to your address |
| They can write, but not join the call | Ports 7882 (UDP), 7881 (TCP) and 3478 (UDP), and [whether all parts run](self-hosting.md#check-that-it-keeps-running) |
| It works only at home | The ports are not forwarded in the router |
| Sound or picture breaks up with more people | [Your upload speed](self-hosting.md#how-much-upload-speed-you-need) |

## 7. Look after it

- **Keep a copy of `deploy/secrets/two-factor-key`** somewhere private, such as a password manager. Backups leave it out.
- **Turn on [nightly backups](self-hosting.md#back-up-every-night).**
- **[Update](self-hosting.md#update) often while you test.** New versions of the app can need a newer server, and their notes
  say so.
- **Forgotten passwords** are yours to [set again](self-hosting.md#look-after-it). There is no email for that.
- With strangers on your server, read about [reports that only you can read](self-hosting.md#reports-that-only-you-can-read).
