# Keys that updates must be signed with

The app ships what is in this folder, and installs an update only if one of these keys
signed it. The project owner makes the keys, as [the release guide](../../docs/releasing.md)
says. These files come from that:

- `main.pub` and `backup.pub`: the two public update keys.
- `android.sha256`: the fingerprint of the key that signs the Android app.
- `test.pub`: the public key for test versions, such as `0.3.0-test.57`. The app takes it for
  nothing else, and takes no other key for them.

Without a key for a kind of version, the app can't install that kind.

## Try an update without publishing it

A test build can get its updates from a web server of your own. It checks them as strictly
as a real one, and its Updates page says that it is a test build. Never give one to people.

1. Put throwaway `main.pub` and `backup.pub` keys here, and don't commit them.
2. Build the app with the server's address, which has to end with a slash:

   ```sh
   flutter build linux --release --dart-define=NULL9_TEST_UPDATES=http://192.0.2.1:8000/
   ```

3. Raise the version in `pubspec.yaml` and `CHANGELOG.md`, build again in the same way, and
   sign the result with a throwaway key.
4. On the server, make a folder like this, and run `python3 -m http.server 8000` in it:

   - `releases`: a file with
     `[{"tag_name": "0.3.1", "draft": false, "prerelease": false, "body": "- A change"}]`
   - `download/0.3.1/`: the signed app, `null9-update.json` and `null9-update.json.minisig`

5. Install the older version as people would, and update it from its Updates page.
6. Uninstall the test build and delete the throwaway keys. A test build goes on trusting them,
   and never hears of a real release.
