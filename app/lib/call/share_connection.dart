const _ending = ':share';
const _watching = ':watch';

/// The name of the connection that sends what [device] shares, when a program of its own
/// does that. Its key has the same name. See "Sharing from a separate part" in
/// `docs/call-keys.md`.
String shareConnectionOf(String device) => '$device$_ending';

/// Whether [identity] is such a connection, and not a device in the call.
bool isShareConnection(String identity) => identity.endsWith(_ending);

/// Whether [identity] only receives shares, for someone who is not in the call. See "The
/// connection" in `docs/watch-keys.md`.
bool isWatchConnection(String identity) => identity.endsWith(_watching);
