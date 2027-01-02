# 0031: Bring test versions to Android through an F-Droid list of our own

**Status:** Proposed, 2027-01-01. The project owner approved
[the plan](https://github.com/Sinoffate/null9/issues/1111) that it comes from. It adds to
[decision 0009](0009-test-versions.md) and changes nothing about how versions are signed.

## Context

People with test versions on Android install the first one by hand, and then press **Update** in the app.
[F-Droid](https://f-droid.org) is an app that keeps others up to date. Its own list takes only
open source apps, but people can add any other list.

## Decision

After each test version, GitHub makes a list with the newest three and puts it on GitHub Pages,
at `https://sinoffate.github.io/null9/fdroid/repo`.

- **The same file as the release.** The list is made from what is published. The job downloads each
  app, checks it against the release's signed `null9-update.json`, and stops if the hash differs.
  At the end it follows the finished list as a phone does, and compares the hashes again.
- **Only test versions.** The list is called "Null9 test versions", and says that they are less
  protected. Stable versions get a list of their own, with a key that is offline with the owner.
- **Three jobs.** One signs and publishes the version, one makes and signs the list, and one puts
  it on the website. None runs anything from the app or its packages. The last one has no key. If the
  list fails, the version is out anyway.
- **A small script of ours writes the list,** `release/fdroid_list.py`. F-Droid's own tool would
  bring dozens of packages next to the key. Android's `apksigner` signs it, as that tool does.

### Which key signs what

| Key | Signs | Where the private half is |
| --- | --- | --- |
| Test key for Android | The app itself. Android refuses an update with another one | The environment `test-builds` in GitHub |
| Test key for updates | The release's list of files and hashes, which the app's own updater and this job check | The same |
| **F-Droid test key, new** | The F-Droid list, and nothing else | The same |
| The owner's keys | Stable versions | Offline, with the owner |

The address in [the guide](../installing.md#test-versions-through-f-droid) and its picture code hold the F-Droid key's
fingerprint, and F-Droid refuses a list with another key. The fingerprint is in `release/fdroid-test.sha256` too, and the job stops if the
key in GitHub is another one. Without that file there is no list.

## Who updates the app

Something that installed Null9 also updates it. Otherwise two programs would replace the same files.

| How Null9 got there | How the app knows | What the app does |
| --- | --- | --- |
| F-Droid, or another app like it | Android names the app that installed this version | Leaves it to that app |
| A downloaded file, or the app itself | Android names its own installer, or Null9 | Updates itself, as before |
| winget | winget starts the installer with `/INSTALLEDBY=winget`, which leaves the file `installed-by` beside the app | Leaves it to winget |
| A package for Arch | The package has the file `installed-by` with `pacman` in it | Leaves it to pacman |

Then the page "Updates" says who does it and has no button to install. The app doesn't ask whether it may look for new
versions, and looks only when someone presses the button. Installing a file by hand makes the app
update itself again.

## If the F-Droid key is lost or stolen

- **Lost:** we make a new one with `python3 -I release/make_test_keys.py fdroid --replace`. F-Droid refuses a list with
  another key at the same address, so people remove the list and add it again. Null9 stays installed with all its settings,
  because its own key is the same.
- **Stolen:** the same. The thief also needs our GitHub account to change the website. The app can't be replaced with
  this key alone, because Android checks the app's own key. The list could offer other apps, and F-Droid asks before it
  installs one.
- **The test key for Android is another matter.** If that one is lost or stolen, everyone with a test version
  installs it again by hand, as decision 0009 says.

Someone who takes over our GitHub account has all three test keys, and can send a harmful test
version this way as well. That is the risk that decision 0009 accepts, for people who chose test versions only.

## What follows

- GitHub sees the internet address of everyone who has the list, every few hours. The app's own updates ask it at most once an hour.
- F-Droid reads the list about every 4 hours and installs new versions once a day, while the phone rests on Wi-Fi.
  Test versions come out more often. Who wants each one at once stays with the app's own updates.
- GitHub Pages allows 1 GB and about 100 GB of traffic a month. Three versions take about 250 MB, and the traffic is enough for about 40 people who update every day.
- The website holds one thing today. The stable list has to go into the same website later, because each new one replaces it whole.
- Everyone has to add the list again if the address changes, so it stays.

## Other ways we looked at

- **F-Droid's own list** needs an open source licence, and F-Droid would build the app itself.
- **The apps on the releases page only,** with the list leading there, isn't possible. F-Droid wants them beside the list.
- **One list for both kinds** would show test versions to people who want stable ones, and mix the keys.
- **Signing the list with the Android test key** would save a secret, but the new key can be replaced alone.
