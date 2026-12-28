const _ending = ':share';
const _voice = ':voice$_ending';
const _watching = ':watch';

/// The name of the connection that sends what [device] shares, when a program of its own
/// does that. Its key has the same name. See "Sharing from a separate part" in
/// `docs/call-keys.md`.
String shareConnectionOf(String device) => '$device$_ending';

/// The name of the connection that sends the voice of who shares to those who only watch.
/// It ends like the one above, so older apps don't list it as someone in the call.
String voiceConnectionOf(String device) => '$device$_voice';

/// The device whose voice [identity] sends to viewers. Null if it is no such connection.
String? speakerToViewers(String identity) => identity.endsWith(_voice)
    ? identity.substring(0, identity.length - _voice.length)
    : null;

/// Whether [identity] only sends something of a share, and is not a device in the call.
bool isShareConnection(String identity) => identity.endsWith(_ending);

/// Whether [identity] only receives shares, for someone who is not in the call. See "The
/// connection" in `docs/watch-keys.md`.
bool isWatchConnection(String identity) => identity.endsWith(_watching);
