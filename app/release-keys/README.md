# Keys that updates must be signed with

The app ships what is in this folder, and installs an update only if one of these keys
signed it. The project owner makes the keys, as [the release guide](../../docs/releasing.md)
says, and adds three files:

- `main.pub` and `backup.pub`: the two public update keys.
- `android.sha256`: the fingerprint of the key that signs the Android app.

Until the first two are here, the app only says that a new version is out.
