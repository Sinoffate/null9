# 0009: Publish test versions that people get in the app

**Status:** Accepted, 2026-12-27. The project owner chose to keep a separate test key in
GitHub, to leave test tags out of the tag rule and to make test versions public.
`security-engineer` approved the design. It adds to [decision 0006](0006-signed-updates.md)
and changes nothing about how stable releases are signed.

## Context

While we test, every fix needs a new build in people's hands. Sending links by hand takes
too long. The keys of decision 0006 are offline with the owner, so they can't sign several
builds a day.

## Decision

GitHub signs and publishes a test version after every change to the app on `main`, and since
[decision 0012](0012-server-updates-from-the-app.md) also after every change to the server. The app
installs it like any update, after the person presses **Update**. People choose between
stable and test versions on the Updates page.

### Names

A test version is called `0.3.0-test.57`. It comes before `0.3.0`, and the number always
rises. Once `0.3.0` is out, the next ones are called `0.3.1-test.58` and so on. GitHub shows
them as pre-releases, which are public.

### Two kinds of keys that never mix

| | Stable versions | Test versions |
| --- | --- | --- |
| Name | `0.3.0` | `0.3.0-test.57` |
| Signed with | The owner's main or backup key | The test key |
| The private key is | Offline, with the owner | A secret in GitHub |
| Android key | The owner's | A test key, also in GitHub |

Every app holds the public half of all three update keys. It takes the test key only for a
test version, and the owner's keys only for a stable one. The version is part of the signed
list, so neither can pass for the other.

**This is an exception to decision 0006, which keeps signing keys out of GitHub.** Whoever
takes over our GitHub account can send a harmful app to everyone who gets test versions. That
is acceptable only because:

- it is a separate key, and the real ones stay offline,
- it reaches only people with test versions, never anyone on stable ones,
- a stable app never looks at test versions until the person turns them on, and it says
  then that they are less protected.

The secrets belong to the environment `test-builds`, which only workflows on `main` can use.
One job reads them. It signs and publishes, and runs nothing from the app or its packages.

### Changing between the two

- **To test versions:** turn on "Get test versions". The next check finds them.
- **To stable versions:** turn it off. The test version stays until a newer stable one is
  out. If the person doesn't want to wait, they can go back to the newest stable one.
- **Going back is the only case where the app installs an older version.** It has to be
  running a test version, and the older one has to be stable, signed by the owner and not
  older than the last stable version when the test version was made. The app knows that one
  from its own patch notes. Otherwise someone could lead people back to an old version with
  known holes.
- **On Android,** a version signed with another key can't replace the one that is there. The
  person removes the app, installs the other one and signs in again. The app says so.

## If the test key is lost or stolen

Run `release/make_test_keys.py versions --replace` and put the new `test.pub` in the app. A stable release
brings it to people on stable versions. **People on test versions have to install one by hand
once.** Their app knows only the stolen key for test versions, so nothing that comes that way
can be trusted.

## What follows

- The workflow keeps the newest 5 test versions and deletes older ones. It deletes only tags
  that look exactly like a test version.
- The rule that protects version tags leaves out `*-test.*`.
- A test version can need a newer server. The notes say in which test version
  the server last changed.
- With test versions, the app looks for a new one at most once an hour, not once a day, and
  still only when it starts.

## Other ways we looked at

- **A test key on the owner's computer** is safer, but needs the owner for every build.
- **A web server of our own** needs someone to run it, and everyone who tests would depend on
  it. GitHub already has the builds.
- **No signature for test versions** would let anyone who can change a release, or the way to
  it, put code on people's computers.
- **A second Android app beside the stable one** would make changing easier, but needs its
  own name, icon and sign-in. It can be added later.
