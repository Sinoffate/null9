# Making a release

For the project owner. [Decision 0006](decisions/0006-signed-updates.md) explains why
releases are signed this way. GitHub builds the files, and you sign them on your own
computer. Nobody can send people an update without your keys, not even with your GitHub
account.

## What you need

- A removable drive for the main keys, and another place for the backup key, such as a
  second drive that you keep somewhere else.
- A password manager. Each key gets its own strong password. Never keep a password with
  the drives.
- These programs:

| | Ubuntu | Arch | Windows |
| --- | --- | --- | --- |
| Python 3.9 or newer | installed | `python` | `winget install Python.Python.3.14` |
| [GitHub CLI](https://cli.github.com/) 2.89 or newer | [its own package source](https://github.com/cli/cli/blob/trunk/docs/install_linux.md) | `github-cli` | `winget install GitHub.cli` |
| [minisign](https://jedisct1.github.io/minisign/) 0.11 or newer | `minisign` | `minisign` | `winget install jedisct1.minisign` |
| Java, for `keytool` | `default-jre-headless` | `jre-openjdk-headless` | comes with Android Studio |
| `apksigner` | `apksigner` | comes with Android Studio | comes with Android Studio |

Android Studio puts `apksigner` in the `build-tools` folder of its SDK, and `keytool` in
its own `jbr/bin` folder. Add both to your `PATH`.

Sign in to GitHub once with `gh auth login`.

## Make the keys

You do this once, before the first release. In these commands, `KEYS` is a folder on
the removable drive and `BACKUP` is one on the other drive.

1. Run `minisign -v`. From version 2 on, minisign makes a new kind of key that the app can't
   use, unless you add `-E`. The commands below have it. Leave it out with 0.11 and 0.12,
   which don't know it.

2. Make the main update key. It asks for a new password:

   ```sh
   minisign -G -E -p KEYS/main.pub -s KEYS/null9-main.key
   ```

3. Make the backup update key:

   ```sh
   minisign -G -E -p BACKUP/backup.pub -s BACKUP/null9-backup.key
   ```

   The last line of both `.pub` files has to start with `RW`. If not, make them again with
   `-E`.

4. Make the Android key. It asks for a new password:

   ```sh
   keytool -genkeypair -keystore KEYS/null9-android.p12 -storetype PKCS12 -alias null9 -keyalg RSA -keysize 4096 -validity 10000 -dname CN=Null9
   ```

5. Show the Android key's fingerprint, and copy the line that starts with `SHA256:`:

   ```sh
   keytool -list -v -keystore KEYS/null9-android.p12
   ```

6. Copy `null9-android.p12` to the other drive too. If this key is lost, everyone has to
   uninstall the Android app and install it again.
7. Copy `backup.pub` to `KEYS`, so that both public keys are there. The signing script
   compares them with the ones in the app.
8. Read `release/sign.py`, and copy it to `KEYS`. You always run this copy. Someone who
   took over your GitHub account could change the one in the repository so that it takes
   your keys.
9. Hand over `main.pub`, `backup.pub` and the fingerprint. These three are public. They go
   in `app/release-keys/` through a pull request, as `main.pub`, `backup.pub` and
   `android.sha256`. The last one holds only the fingerprint, in small letters and without
   colons.

Never copy a `.key` or `.p12` file, or a password, to GitHub, a chat or a cloud drive.
Put the other drive away now. Use these keys for nothing else.

In the repository's settings, add a tag rule that lets only you create, change or delete
tags such as `0.3.0`. A tag starts a release. Let the rule cover all tags, but add two targets
of the kind **Exclude by pattern**: `*-test.*` and `webrtc-*`. Otherwise GitHub can't publish
[test versions](#test-versions) and [our media library](../app/native/webrtc/README.md). The app
builds check the hash of that library, so nobody can swap it unnoticed.

## Release a version

1. Merge a pull request that raises both parts of `version` in `app/pubspec.yaml`, such
   as from `0.2.0+1` to `0.3.0+2`, and gives the version's entry in `app/CHANGELOG.md` a
   date.
2. Tag that commit with the version alone, and push the tag:

   ```sh
   git switch main
   git pull
   git tag 0.3.0
   git push origin 0.3.0
   ```

3. Wait until the Release workflow has made a draft release. It stops if the tag, the
   version or the patch notes do not fit together.
4. Connect the removable drive, and run your copy of the script:

   ```sh
   python3 -I KEYS/sign.py 0.3.0 --keys KEYS
   ```

   It checks that GitHub built the files from `main`, and lists every pull request since
   the last version that you signed. Stop if you don't know one of them, or if it warns
   about new update keys that you didn't make. It then asks for the two passwords, the
   Android key's twice because there are two Android files, signs, and puts the results in
   the draft. It notes in `KEYS/last-signed.json` what you signed.
5. Disconnect the drive.
6. Open the draft on GitHub, read it, and publish it. Leave "Set as a pre-release" off, or
   the app does not see it.

**With the first stable version only:** [`deploy/install.sh`](../deploy/install.sh), which sets up new servers, takes test versions until then. In the
pull request of step 1, change its line `channel="test"` to `channel="stable"`. Its `main_signer` and `backup_signer` have to be the keys in
`app/release-keys/`, and the guide needs its new hash. The docs check refuses the pull request otherwise, and says what is
missing. From the merge until you published the version, nobody can set up a server with the script.

If the script stops, nothing in the draft has changed unless it was already uploading.
To start again, delete the draft and run the workflow again from its page. Do not move a
tag that people may already have seen. Release the next version instead.

## Update the signing script

The version of 2 January 2027 also signs the small Android file and the small Linux file, and refuses
a draft without them. If your copy has no `linux-x64-xz` in it, it is older. The one of 29 December 2026
did the same for the server's file. Older copies have to be replaced.

After that, only when the script says it has to, or a release needs a newer one. With the drive
connected, look at what changed, and copy the new script only if you understand every line
or someone you trust has explained it to you outside GitHub:

```sh
git diff --no-index KEYS/sign.py release/sign.py
```

## Test versions

A test version such as `0.3.0-test.57` comes out by itself after every change to the app or the
server on `main`. The [Test builds](../.github/workflows/test-builds.yml) workflow signs it with keys
that are only for that, as [decision 0009](decisions/0009-test-versions.md) explains.

Its patch notes write themselves, both on GitHub and in the app. They list the lines that
`app/CHANGELOG.md` gained since the test version before it, then the title of every pull
request, and say when the server changed too. So a change that people notice needs its line
there, in words for people who use the app.

You make those keys once. This needs `gh`, `minisign` and `keytool`, but not your drives:

```sh
python3 -I release/make_test_keys.py versions
```

It opens a place for them in GitHub that only `main` can use, puts the private halves there,
and leaves no copy on your computer. Then it prints one public line. Hand that over. It goes
in `app/release-keys/test.pub` through a pull request. Until then, nothing is published.

The script never replaces keys that GitHub has already, unless you add `--replace`. Then put the new line in
`deploy/install.sh` too. Everyone with a test version then has to install one by hand once.

### The F-Droid list

The same workflow keeps [a list for F-Droid](decisions/0031-fdroid-list-for-test-versions.md) up to
date. This is how it was turned on:

1. In the repository's settings, open **Pages**, and choose **GitHub Actions** as the source.
2. Make the key of the list. It also goes straight to GitHub, and leaves no copy with you:

   ```sh
   python3 -I release/make_test_keys.py fdroid
   ```

3. Hand over the line that it prints last. It is the public fingerprint, and goes in
   `release/fdroid-test.sha256` and the install guide through a pull request.

The script stops if GitHub has a key for the list already. `--replace` makes a new one. Then everyone
has to remove the list and add it again.

## Replace a key

Do this if a key is lost or may be stolen. Decision 0006 says what each case means for
people.

1. Make a new main and backup key as above, in new folders. Put both new public keys in
   one of them, `NEW_KEYS`, and in `app/release-keys/`.
2. Release a new version, signed with the old key that is still good:

   ```sh
   python3 -I KEYS/sign.py 0.3.1 --keys KEYS --new-keys NEW_KEYS
   ```

   If that is the backup key, copy it to `KEYS` first, and add `--backup`. The script
   checks that the app holds your new keys, and asks once more.
3. In `deploy/install.sh`, put both new public keys, as the docs check asks, and in `replaced_signer` the old one that signed this
   version. Take that out again once the next version is out.
4. Move the Android key, `sign.py` and `last-signed.json` to `NEW_KEYS`, and use that
   folder from the next release on. Never delete the release that replaced
   them, because apps that missed it need it to go on.

The script refuses a key that the last published version does not know.

The Android key can only be replaced with Android's
[key rotation](https://developer.android.com/tools/apksigner). The script cannot do that
yet.
