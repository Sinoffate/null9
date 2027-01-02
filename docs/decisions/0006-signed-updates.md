# 0006: Sign every release, and let the app install updates

**Status:** Accepted, 2026-12-26. The project owner chose to hold the signing keys, and
`security-engineer` approved the design.

## Context

People should be able to update Null9 from inside the app on Windows, Linux and
Android. An updater can put code on everyone's computer, so it is the most valuable thing
to attack. Taking over our GitHub account must not be enough to ship an update.

## Decision

Each release carries a signed list of its files. The app installs a file only if the
signature, version, size and hash are all right, and only after the person presses
Update.

### The signed list

A release has two extra files: `null9-update.json` and its
[minisign](https://jedisct1.github.io/minisign/) signature, `null9-update.json.minisig`.

```json
{
  "format": 1,
  "version": "0.3.0",
  "files": [
    { "system": "windows-x64", "name": "null9-windows-x64.exe", "size": 1, "sha256": "…" },
    { "system": "linux-x64", "name": "null9-linux-x64.tar.gz", "size": 1, "sha256": "…" },
    { "system": "linux-x64-xz", "name": "null9-linux-x64.tar.xz", "size": 1, "sha256": "…" },
    { "system": "android", "name": "null9-android.apk", "size": 1, "sha256": "…" },
    { "system": "android-arm64", "name": "null9-android-arm64.apk", "size": 1, "sha256": "…" }
  ]
}
```

The app checks the signature with
[`minisign-verify`](https://crates.io/crates/minisign-verify) (MIT, no dependencies, by the
author of minisign), through the Rust library that [call keys](0002-call-keys-with-mls.md)
also need. Support for old-style signatures (`allow_legacy`) is off. We write no
cryptography. The hashes GitHub shows do not count, because whoever
can change a release can change those too.

The last entry is the same Android app with only what the processor of nearly every phone needs, a
third as large. It is made from the large file without building again, so both hold the same code
and have the same version. Such a phone takes the large file only if the signed list does not name
the small one at all. If that entry or its file is wrong, the app stops, and never tries the other.

`linux-x64-xz` is the same Linux archive, packed a fifth smaller, and follows the same rule. The app asks
for it only if the computer has `xz`. The `.tar.gz` stays in every release, because installed apps from
before know no other, and people skip versions. The computer's own `xz` is trusted as much as its `gzip`: it
only gets bytes that passed every check. If it can't unpack them, the update stops.

### What the app does

1. It finds a newer version with the check on the Updates page.
2. The person presses **Update**. Nothing is downloaded before that.
3. The app goes through the releases from newest to oldest, down to its own version. For
   each, it downloads the list and signature, and checks the signature before reading
   anything in the list. The list's version must equal the release's.
4. It takes the newest release that it can verify and that is higher than the installed
   version. It never installs an older or equal one.
5. It downloads the one file for its system, and stops if the size grows past the signed
   size. The address is built from the version and file names fixed in the app. Redirects
   may only go, over HTTPS, to the GitHub download hosts that the app lists by name.
6. It checks the size and hash. A file that fails is deleted and the person is told.
7. It offers **Restart to update**. During a call it waits until the call ends.

Step 3 matters when a key was replaced. An app that missed that release cannot verify
newer ones, so it installs that release first and the newest one after it. A test covers
an app that skipped the release.

If the app closes before the update is installed, it deletes the file at the next start.
The download goes to a new folder that only this user can write to. The app keeps the file
open from the check until it is used, and uses that same file, so that it cannot be
swapped in between.

### Installing

| System | How | Asks for a password |
| --- | --- | --- |
| Windows | A normal installer that installs for one person only | No |
| Linux (Ubuntu and Arch) | An archive unpacked beside the old version in the person's own folder, then one link is switched to it | No |
| Android | The app hands the file to Android's installer | Android asks the person to confirm |

- **Linux:** if Null9 was installed by the system's package tool, the app only says that a
  version is out. It never asks for a password or runs anything as administrator.
- **Android:** the app needs the permission to install apps, which the person grants in
  Android's settings. Android refuses an update signed with a different key. A version
  published in an app store must leave the updater out.

## Keys

The project owner holds these offline. GitHub never has them:

| Key | Used for | If lost | If stolen |
| --- | --- | --- | --- |
| Main update key | Signing each list | Sign with the backup key | See below |
| Backup update key, kept in another place | Replacing the main key | Make a new one, and ship it in a release signed with the main key | See below |
| Android release key | Signing every Android version | People must uninstall and install again | Move to a new key with Android's key rotation |

- The app holds both public update keys and accepts either.
- The main key and the Android key are on a removable drive with a strong password. It is
  connected to the owner's computer only to sign. The backup key is never on that computer
  in normal use, and is kept in another place. It is as powerful as the main key, so it
  needs the same care.
- A copy of the Android key is kept with the backup key, because losing it would make
  everyone install the app again. No password is ever kept with the drives.
- The update keys are used for nothing else.
- **To replace a key,** publish a release that holds the new pair and is signed with
  the key that is still good. Apps that install it no longer accept the old one. Never
  delete that release, because apps that missed it need it to go on.
- **If a key is stolen,** do that at once and publish a security notice. The thief also
  needs to change our GitHub releases to reach anyone. An app that has not installed the
  replacement stays at risk, so the notice says to install it.
- **If both update keys are lost,** people must install the next version by hand.
- Private keys have a strong password and never go in the repository, an issue, a chat or
  a GitHub secret.

## Making a release

1. The owner tags a commit on `main` with the version alone, such as `0.3.0`. The release
   workflow checks that it matches `app/pubspec.yaml` before the plus sign. The build
   number after the plus must rise every time, because Android refuses a lower one.
2. One job builds the files with read access only. A second job puts them in a draft
   release, with GitHub's proof of where they came from.
3. The owner runs one script on their own computer. They keep their own copy of it with
   the keys, and replace it only after reading what changed, because someone who controls
   our GitHub account can change the one in the repository. It works in this order:
   - Refuse a commit that is not on `main`, or if any commit since the last version that
     the owner signed did not come from a merged pull request.
   - Download the files, and check GitHub's proof of the workflow and commit.
   - List all those pull requests. If the version holds other update keys than the last
     one, say so, check them against the owner's own copies, and ask separately.
   - Ask for the key's password.
   - Sign both Android files, which changes them.
   - Take every size and hash, write the list, and sign it.
4. The owner uploads the results and publishes the release.

## What this does not stop

- **A bad change that got merged.** The signature proves who released a file, not that
  the code is good. Reviews cover that.
- **A build changed inside GitHub.** Someone who controls our account could run a changed
  workflow. The script checks the commit, and the owner must know that it is the reviewed
  one. Builds that anyone can repeat exactly would close this gap, later.
- **A harmful first download.** The app checks updates, not its own first install. The
  install guide prints the public key and the command to check a download by hand.
- **Hiding an update.** Someone who controls our releases can hide new versions, but
  cannot make an app install a wrong or older one.
- **A harmful program already running as the same person.** See "What we do not promise"
  in the [security model](../security-model.md).

## Other ways we looked at

- **[desktop_updater](https://pub.dev/packages/desktop_updater)** also uses signed lists,
  but calls its Linux support a preview, and does not cover Android.
- **[velopack_flutter](https://pub.dev/packages/velopack_flutter)** describes no signature
  check for downloads, and calls its Linux support untested.
- **System package sources** for Ubuntu and Arch need a source to host and a second key,
  and do nothing for Windows or Android. They can be added later.
- **A key in GitHub's secrets** makes releases automatic, but then a stolen GitHub account
  can ship an update.

## What follows

- The Rust library must be in the app first, and `minisign-verify` needs a row in
  [dependencies](../dependencies.md) when it is added.
- `infrastructure-engineer` adds the Windows installer, the draft release and the signing
  script. The app ID and the Android key should not change after the first release.
- The owner protects version tags in the repository's settings, so that only they can
  start a release.
- Test builds may carry a throwaway Android key. If so, people must uninstall them before
  the first release.
- The Linux archive cannot install system libraries. The app or its instructions must
  name any that it needs.
- Windows warns about programs from unknown publishers. Removing that warning needs a
  paid certificate, which is a separate choice.
- **Google will limit apps from outside its store.** From 2027, Android's rules for
  verified developers
  [roll out worldwide](https://developer.android.com/developer-verification/guides/faq).
  Apps from an unregistered developer, and their updates, will then install only after a
  one-time setup with a day's wait, or from a computer. A free account without an ID
  check covers up to 50 devices. A full account needs an ID check and costs 25 US dollars.
  The owner should choose before the public release.

## Not checked yet

- Nothing here has been built or tried on any system.
- The licences of the two packages we did not choose.
- How Windows treats an unsigned installer that the app itself downloaded.
