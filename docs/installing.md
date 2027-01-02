# Installing the app

For a first time with pictures, see [Get started as a tester](getting-started.md). This page has
the details.

Every version is on the [releases page](https://github.com/Sinoffate/null9/releases). So far there are
only [test versions](#test-versions), marked as pre-releases. The newest is at the top.

| System | File | How |
| --- | --- | --- |
| Windows 10 or newer | `null9-windows-x64.exe` | Open it. It installs for you alone and needs no administrator |
| Ubuntu 22.04 or newer, Arch | `null9-linux-x64.tar.gz` | See below |
| Android | `null9-android.apk` | Open it, and allow your browser or file app to install apps when Android asks |

Windows may warn about an unknown publisher, because we have no paid certificate. Check
the download first, as described below, then choose **More info** and **Run anyway**.

On Android, `null9-android-arm64.apk` is the same app in a third of the size. It fits nearly every
phone, and the app takes it by itself when it updates. If Android says that it can't be installed,
use `null9-android.apk`, which fits all of them.

## Test versions

Test versions have the newest changes, and their faults. To get them, turn on **Get test
versions** on the app's Updates page. Turn it off to go back to stable ones. You can also
install one from the releases page, where they are marked as pre-releases.

On Android, a test version can't replace a stable one, or the other way round. Remove the app
first, and sign in again afterwards.

Test versions are less protected than stable ones: whoever took over our GitHub account could
send a harmful one. [Decision 0009](decisions/0009-test-versions.md) explains why.

### Test versions through F-Droid

On Android, [F-Droid](https://f-droid.org) can keep the test versions up to date. It reads our own
list, which is not part of F-Droid's.

1. Install F-Droid.
2. In its settings, open the repositories, add a new one, and scan this picture code:

   ![Picture code with the address of the list](pictures/fdroid-test-versions.png)

   Without a second screen, open the address below on the phone and press **Add it to F-Droid**:

   ```text
   https://sinoffate.github.io/null9/fdroid/repo?fingerprint=B6ADBF8BBD9E48E52591DF96C23A5E975FCE4246051233B0831766013A2C88DF
   ```

3. Press **Add repository**. F-Droid checks the list against the fingerprint in the address. If you typed
   the address without it, compare what F-Droid shows for the list later. The right fingerprint is:

   ```text
   B6AD BF8B BD9E 48E5 2591 DF96 C23A 5E97
   5FCE 4246 0512 33B0 8317 6601 3A2C 88DF
   ```

4. Look for Null9 in F-Droid and install it. If you have a test version already, press **Update** there
   once, and you stay signed in.

F-Droid then also updates Null9, and Null9's own Updates page leaves it to F-Droid. F-Droid looks
for new versions every few hours. To go back to updates in the app, install the file from the releases page by
hand.

The list is on GitHub Pages. GitHub sees your internet address each time F-Droid reads it. The list is as
protected as the test versions themselves, and no better. [Decision
0031](decisions/0031-fdroid-list-for-test-versions.md) says which key signs what.

## Linux

```sh
tar -xf null9-linux-x64.tar.gz
null9/install.sh
```

`null9-linux-x64.tar.xz` holds the same and is smaller. The app takes it by itself when it updates.

This installs Null9 for you alone, in `~/.local/share/null9`, and adds it to your apps. If
a library is missing, it says which, and how to install it. To remove Null9:

```sh
rm -r ~/.local/share/null9
rm ~/.local/bin/null9 ~/.local/share/applications/io.github.sinoffate.null9.desktop
rm ~/.local/share/icons/hicolor/scalable/apps/io.github.sinoffate.null9.svg
```

## Notifications on Android

Notifications are off until you turn them on under **Settings > Notifications**. Null9 then
keeps running while it is closed, and Android shows a lasting notification about that. You
can hide it by pressing it for a while.

Android's battery saving can hold notifications back while the phone sleeps. The same page
says so, and opens the phone's list of apps. Find Null9 there, and choose not to optimize
it. Some phones have more settings like this. [Don't kill my app](https://dontkillmyapp.com)
lists them for each brand.

## On an Android TV

The Android file also works on a TV, or a box for one, with Android 7 or newer. It shows
the normal view, moved through with the remote. Test versions also have a view made for the couch. Turn on
"Try what comes after 0.5.0" under **Settings > Updates**, and start Null9 again. There you only listen, and Null9 never
asks for a microphone.

1. Install **Downloader** by AFTVnews from the TV's Play Store, and open it.
2. Go to `github.com/Sinoffate/null9/releases`, and choose `null9-android.apk` under the newest
   version.
3. The TV asks whether Downloader may install apps. Allow it, go back, and choose
   **Install**.
4. Null9 now stands among the TV's apps.

If the TV never asks in step 3, open **About** in its settings, press the line with the build
number until it says that you are a developer, and try again.

With a computer on the same network, [adb](https://developer.android.com/tools/adb) does it too.
Turn on network debugging in the TV's developer options first:

```sh
adb connect <address of the TV>
adb install null9-android.apk
```

Once Null9 is installed, close what you opened for it:

- In the TV's settings, take back Downloader's permission to install apps. With it, Downloader could
  offer you any other app too.
- Turn network debugging off again. While it is on, any device on your network can ask to control
  the TV.

With the remote, the arrows move a white frame, and the middle button presses what is in it. In a
text field, "Back" closes the keyboard, and the middle button opens it again.

## Voice channels on the Android home screen

For now, this is only in test versions, once you turn on **Try what comes after 0.5.0** under
**Settings > Updates**. The server has to be new enough too.

Press an empty place on the home screen for a while, choose **Widgets**, and look for Null9. Then choose
up to 4 voice channels of one server. A press on one of them joins its call.

- To stay up to date while Null9 is closed, it needs **Notifications on this phone**, as above.
- Without a connection, the widget says how old it is. After 30 minutes it no longer says who is there.
- Others may see your home screen. **Show numbers, not names** is in the same window, and under
  **Settings > Notifications**.

## Check your first download

The app checks its own updates, but nothing checks the first download for you. To do it by
hand, install [minisign](https://jedisct1.github.io/minisign/), and download
`null9-update.json` and `null9-update.json.minisig` from the same release.

1. Check the list. This is the public key for test versions. Stable versions will have another
   one, which will be printed here once it exists:

   ```sh
   minisign -Vm null9-update.json -P RWTb26RFPM62oWHkyGQV1Ea3e71sn2/t3T11e9tMLpNs3gHTTaRsgC+Y
   ```

   It should say "Signature and comment signature verified", and name the version you chose.

2. Show the hash of your file, and compare it with the `sha256` for that file in
   `null9-update.json`:

   ```sh
   # Linux
   sha256sum null9-linux-x64.tar.gz
   # Windows, in PowerShell
   Get-FileHash null9-windows-x64.exe
   ```
