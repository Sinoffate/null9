# Get started as a tester

Install Null9, join a server, and make your first call.
Null9 is a test version. It changes almost every day and has faults, and finding them is how
you help.

**You need an invite.** It looks like `voice.example.org#` followed by a code, and comes from the person who
runs the server. There is no public server to join. If nobody invited you, you can
[run your own](first-server.md).

## 1. Install the app

Open the [releases page](https://github.com/Sinoffate/null9/releases). The newest version is
at the top. Under "Assets", download the file for your system:

| System | File |
| --- | --- |
| Windows 10 or newer | `null9-windows-x64.exe` |
| Ubuntu 22.04 or newer, Arch | `null9-linux-x64.tar.gz` |
| Android | `null9-android.apk` |

There is no version for Mac, iPhone or iPad.

**Windows:** open the file. Windows may say "Windows protected your PC", because we have no paid
certificate. Choose **More info**, then **Run anyway**. If your virus protection blocks or
removes Null9, leave the protection on, stop there and [tell us](#5-tell-us-what-went-wrong).

**Android:** open the file, and allow your browser to install apps when Android asks.

**Linux:** run these where you downloaded the file, as yourself and not as root. Then start
Null9 from your apps.

```sh
tar -xf null9-linux-x64.tar.gz
null9/install.sh
```

To make sure that nobody changed the file on its way to you, you can
[check your download](installing.md#check-your-first-download) before you open it.

## 2. Join with your invite

1. Start Null9. It asks whether to check for new versions. **Check** is a good choice for
   testers, because there is one on most days.
2. Press **I have an invite**, paste the whole invite, and press **Continue**.
3. The app shows who runs the server. Choose the name that others see, a username, and a password
   of at least 10 characters. Then press **Make account**.

![Making an account on voice.example.org, with who runs it and the youngest age allowed](pictures/make-account.png)

Your account is only for this server. Keep the password in a password manager. If you forget it, nobody can
send you a new one by email. Only the person who runs the server can set another.

They can read the text messages in channels, and see who is in a call and when they talk. Calls themselves are
encrypted between the people in them.

**Got a link or a picture code?** It opens a page in your browser. If "I have Null9 already"
does nothing there, press **Copy invite** and paste it in the app as above.

## 3. Test your microphone

Open **Settings** at the top right, then **Voice and sound**. Put on headphones, press
**Test my microphone** and say something. You hear yourself as others would.

![Voice and sound in the settings, while the microphone test runs](pictures/microphone-test.png)

- **You hear nothing:** pick another microphone or speaker at the top of the page.
- **It says "Closed" while you speak:** move the slider to the left.
- **You would rather hold a key to talk:** choose **While I hold a key**, and pick the key.

## 4. Make your first call

Press a voice channel in the list on the left, such as Lounge. You join at once. When you speak, it says
"Others hear you" at the bottom left.

![A call in Lounge with Sam talking and Alex listening](pictures/in-a-call.png)

These are worth trying first:

- **Share** shows your screen or one window to the others. This doesn't work from Android yet.
- Press a text channel to write, and the paper clip there to send a file or a picture.
- Right-click someone in the call to change how loud you hear them.
- **Settings > Look** changes the colours, and the whole look of the app.

Want more, and more faults? Under **Settings > Updates** there are two switches: **Try what is coming
in 0.5.0** and **Try what comes after 0.5.0**. They show what is still being built.

## 5. Tell us what went wrong

[Report a problem](https://github.com/Sinoffate/null9/issues/new?template=problem.md) on GitHub.
You need a free account there. Without one, tell the person who invited you.

- Say what you did, what you expected, and what happened instead.
- Add your version, from **Settings > Updates**, and your system.
- **Everyone on the internet can read it.** Leave out the server's address, invites, passwords and
  other people's names, also in pictures.

Found a way to harm someone or read what you shouldn't? Report that
[privately](../SECURITY.md) instead.

## If something doesn't work

Null9 has short answers in the app: open **Settings**, then **Help** at the bottom of the list, or press **Help** before
you sign in. Type what is wrong, such as "nobody hears me". They work without internet too. These are the same answers:

- [Starting](../app/help/starting.md): [your invite isn't accepted](../app/help/starting.md#my-invite-isnt-accepted),
  [the server doesn't answer](../app/help/starting.md#the-server-doesnt-answer), or
  [Null9 asks for your password at each start](../app/help/starting.md#null9-asks-for-my-password-at-each-start)
- [Talking](../app/help/talking.md): [nobody hears you](../app/help/talking.md#nobody-hears-me), or
  [your talk key does nothing in a game](../app/help/talking.md#my-talk-key-does-nothing-in-a-game)
- [Sharing and streaming](../app/help/sharing.md)
- [Writing](../app/help/writing.md)
- [Running a server](../app/help/server.md)

If a new feature is missing, the server may need an update first. The patch notes under **Settings > Updates** say so.

More about installing, updating and removing Null9 is in [Installing the app](installing.md).
