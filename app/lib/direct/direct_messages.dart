import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_source.dart';
import '../files/outgoing_file.dart';
import '../own_login/models.dart';
import '../two_factor/models.dart';
import '../voice_messages/voice_draft.dart';

/// Private conversations, as the screens see them. Keys, storing and sending are behind
/// this, and `docs/direct-messages.md` says how they work.
///
/// Everything here is known on this device already, so reading it never waits. What
/// changes tells the listeners. They also hear when the name, state, hold or unread
/// messages of any of [chats] change. An action throws an [ApiException] if it did not work,
/// with a message for the person.
abstract interface class DirectMessages implements Listenable, FileSource {
  DirectAccess get access;

  /// Every conversation that the server or this device has, the last used first. Requests
  /// are among them. The own conversation, which holds only the person's devices, is not.
  List<DirectChat> get chats;

  /// The conversation of two with [userId], or a new one that exists only here. The server
  /// hears of a new one with the first message.
  DirectChat chatWith(String userId);

  /// A new group that exists only here until the first message. [userIds] leaves out the
  /// person themselves. An empty [name] means none.
  DirectChat newGroup(Set<String> userIds, {String name = ''});

  /// What other people wrote while the app was connected, for notifications. Whatever does
  /// not notify, such as a reaction, is not among it.
  Stream<DirectArrival> get arrivals;

  /// The ids of conversations that were read to the end, here or on another device, or that
  /// are gone.
  Stream<String> get cleared;

  /// Finds whole words in what is stored on this device, the newest first. Nothing leaves
  /// the device.
  Future<List<DirectFound>> search(String words);

  WhoMayWrite get whoMayWrite;
  Future<void> setWhoMayWrite(WhoMayWrite choice);

  /// Whether this device connects directly to people whom the person accepted, which shows
  /// them its internet address. Null if this server can't help with that.
  bool? get connectDirectly;

  /// Whether the person never chose that. Until then nothing connects directly.
  bool get asksToConnect;
  Future<void> setConnectDirectly(bool isOn);

  /// The person's own devices, this one first.
  List<OwnDevice> get ownDevices;

  /// Says on this device that it belongs to the person, so that the others ask about it.
  Future<void> askToBeApproved();

  /// Lets [device] into the own group, after which [ownCode] has the code to compare.
  Future<void> beginApproval(OwnDevice device);

  /// The code to compare between this device and [device], or null while there is none.
  /// The other device shows the same.
  String? ownCode(OwnDevice device);

  /// The person says that both devices show [seen]. Answers false, and does nothing, if the
  /// code has changed since. On the approving device this also adds the other one to the
  /// conversations.
  Future<bool> confirmOwnCode(OwnDevice device, {required String seen});

  /// Ends the sign-in of [device] and has everyone forget its key. For "Not mine", "It is
  /// different" and a lost device. Answers the devices that only [device] had let in, because
  /// whoever had it may have let in one of their own. Mostly there are none.
  Future<List<OwnDevice>> endDevice(OwnDevice device);

  /// Copies of older messages between this device and the person's others, also those that
  /// they can be asked about.
  List<DirectCopy> get copies;

  /// How many files of messages are on this device, and how large they are together.
  Future<({int files, int size})> filesToCopy();

  /// Copies every message on this device to [device], which has to be approved. It is done
  /// once that device can load them. [withFiles] also sends the files, which takes longer.
  Future<void> copyTo(OwnDevice device, {bool withFiles = false});

  /// The person said no, or has seen how it went. Stops the files that were not sent yet, and
  /// does nothing while the messages are on their way.
  Future<void> closeCopy(DirectCopy copy);

  /// The sealed copy of the messages on the server, which only the backup code opens.
  DirectBackup get backup;

  /// A new code, which counts only after [turnOnBackup].
  NewBackupCode makeBackupCode();

  /// Keeps a backup that [code] opens from now on, in place of any other. The person should
  /// have the code by then. It is uploaded after this, which can take a while.
  Future<void> turnOnBackup(NewBackupCode code);

  /// Brings back what is in the backup. [typed] is the code from the person, or null for the
  /// key that this device has. What came back stays if it ends halfway.
  Future<DirectRestored> restoreBackup({String? typed});

  /// Deletes the backup on the server for good. No device adds to it any more.
  Future<void> deleteBackup();

  /// The person doesn't want to be asked about the backup now.
  Future<void> putOffBackup();

  /// Goes on with this device alone, without the ones before.
  Future<void> startOver(Identity who, {Proof? proof});

  /// Ends it with the sign-in. With [erases], which only the person can cause, everything
  /// that it kept on this device goes too, keys first.
  Future<void> close({required bool erases});
}

/// Whether this device can have private conversations.
enum DirectAccess {
  /// It is not known yet.
  loading,

  /// The server is older than private messages.
  notOnServer,

  /// The system has no safe place for keys.
  noKeyStore,

  /// The person has another device that has to let this one in, or they start over.
  notApproved,

  /// The others were asked. [DirectMessages.ownCode] has a code once one of them said yes.
  waiting,
  ready,
}

enum WhoMayWrite {
  /// People whom the person accepts. Chosen at the start.
  accepted,

  /// Everyone who shares a server with the person.
  everyone,
  nobodyNew,
}

/// One conversation. It is the same object as long as the person is signed in, also when
/// the server makes one out of what existed only here.
abstract interface class DirectChat implements Listenable {
  /// Never changes, and is no id that the server knows.
  String get key;

  /// Null before the first message was sent.
  String? get id;
  bool get isGroup;

  /// Everyone in it but the person themselves.
  List<DirectPerson> get others;

  /// What the group was called, or empty. Written by someone else, so never trusted.
  String get name;

  /// Who may take people out of the group. Null for two people.
  String? get runBy;

  DirectState get state;

  /// Messages that count as unread.
  int get unread;

  /// The number of the newest entry that this device has heard of, or 0.
  int get newest;

  /// When something was written here last, or null if nothing was.
  DateTime? get lastAt;

  /// Whether new messages notify.
  bool get notifies;
  Future<void> setNotifies(bool notifies);

  /// What was written and what happened, oldest first. Empty until [open].
  List<DirectEntry> get entries;
  bool get isLoaded;
  bool get hasOlder;

  /// Reads the newest entries from this device, and keeps up with what comes.
  Future<void> open();
  Future<void> loadOlder();

  /// Loads as far back as the message with [id].
  Future<void> loadTo(String id);

  /// Messages with files on this device, but no voice messages, the newest first. The next
  /// ones are those [before] the number of the last one, and there are no more once it is
  /// empty.
  Future<List<DirectMessage>> messagesWithFiles({int? before});

  /// The person's own messages that the server does not have yet, oldest first. One leaves
  /// as it appears in [entries], with the same id.
  List<DirectOutgoing> get outgoing;

  /// What someone started to write here, and the files they added. Kept while the app runs.
  String get draft;
  set draft(String text);
  ValueNotifier<List<OutgoingFile>> get draftFiles;

  /// A voice message that is recorded or waits to be sent. Only in memory, and thrown away
  /// with the end of [DirectMessages].
  ValueNotifier<VoiceDraft?> get voiceDraft;

  /// Why nothing can be sent now, or null if it can. Before [id] is set this can come a
  /// moment after opening, once the devices of the others are known.
  DirectHold? get hold;

  /// Puts a message into [outgoing]. It goes out by itself once that is possible.
  void send(
    String body, {
    String? replyTo,
    List<OutgoingFile> files = const [],
  });
  void retry(DirectOutgoing message);
  void discard(DirectOutgoing message);

  Future<void> edit(DirectMessage message, String body);

  /// Asks every device in the conversation to delete it.
  Future<void> delete(DirectMessage message);
  Future<void> react(
    DirectMessage message,
    String emoji, {
    required bool reacted,
  });

  /// The person has seen everything in it.
  void markRead();

  /// For a request. Declining ends it for good and removes it from the list.
  Future<void> accept();
  Future<void> decline();

  /// For a group.
  Future<void> rename(String name);
  Future<void> add(Set<String> userIds);
  Future<void> takeOut(String userId);

  /// Leaves the group. Without [keepsMessages], what is on this device goes too.
  Future<void> leave({required bool keepsMessages});

  /// Deletes what is on this device. The others keep theirs.
  Future<void> emptyHere();

  /// Every device that can read this, also the person's own.
  List<DirectDevice> get devices;

  /// The code to compare with [device], as in a call, or null if there is none now. The
  /// person has to start again when it is not the same any more.
  DirectCode? codeOf(DirectDevice device);

  /// The person says that the other side reads the same as [seen]. Answers false, and does
  /// nothing, if any of it has changed since.
  Future<bool> confirmCode(DirectDevice device, DirectCode seen);

  /// The person writes to devices that nobody confirmed. Only where
  /// [HoldNewDevice.maySendAnyway]. They stay [DirectTrust.nobody].
  Future<void> sendAnyway(HoldNewDevice hold);

  /// The person says that those who had left may be here again.
  Future<void> letStay(HoldReturned hold);

  /// The person goes on after [HoldNotPrivate]. This device asks to be put back.
  Future<void> goOn();

  /// Takes a device out that stands under the person's own name.
  Future<void> removeUnknown(DirectDevice device);
}

@immutable
class DirectPerson {
  const DirectPerson({
    required this.id,
    required this.name,
    required this.username,
  });

  final String id;

  /// The last name that the server gave for them. It stays when they share no server with
  /// this person any more.
  final String name;
  final String username;
}

enum DirectState {
  open,

  /// Someone new wrote, and the person has not accepted that yet.
  request,

  /// Nobody can write. The server does not say why, so the app doesn't either.
  closed,
}

/// Why nothing can be sent in a conversation.
@immutable
sealed class DirectHold {
  const DirectHold();
}

/// [devices] are new, and nobody confirmed them.
class HoldNewDevice extends DirectHold {
  const HoldNewDevice(this.devices, {required this.maySendAnyway});

  final List<DirectDevice> devices;

  /// False if the person had verified one of them before. Comparing codes is the only way
  /// then.
  final bool maySendAnyway;

  @override
  bool operator ==(Object other) =>
      other is HoldNewDevice &&
      other.maySendAnyway == maySendAnyway &&
      listEquals(other.devices, devices);

  @override
  int get hashCode => Object.hash(maySendAnyway, Object.hashAll(devices));
}

/// [people] had left the group or were taken out, and are in it again. This device can't know
/// whether someone added them. Ends with [DirectChat.takeOut] or [DirectChat.letStay].
class HoldReturned extends DirectHold {
  const HoldReturned(this.people);

  final List<DirectPerson> people;

  @override
  bool operator ==(Object other) =>
      other is HoldReturned && listEquals(other._ids, _ids);

  List<String> get _ids => [for (final one in people) one.id];

  @override
  int get hashCode => Object.hashAll(_ids);
}

/// A device under the person's own name that they don't know. It ends with
/// [DirectChat.removeUnknown], or with comparing codes as with anyone else's device.
class HoldOwnDevice extends DirectHold {
  const HoldOwnDevice(this.device);

  final DirectDevice device;

  @override
  bool operator ==(Object other) =>
      other is HoldOwnDevice && other.device == device;

  @override
  int get hashCode => device.hashCode;
}

/// A rule for the group was broken, so it is not private any more. Ends with
/// [DirectChat.goOn].
class HoldNotPrivate extends DirectHold {
  const HoldNotPrivate();
}

/// The one refusal for all reasons.
class HoldRefused extends DirectHold {
  const HoldRefused();
}

/// Three messages wait until the other one accepts.
class HoldThreeWaiting extends DirectHold {
  const HoldThreeWaiting();
}

/// What the app knows about a device in a conversation. It never turns one into another by
/// itself.
enum DirectTrust {
  /// The person compared codes with it.
  verified,

  /// Another device of the same person confirmed it.
  confirmed,

  /// It was there when the conversation began, and nobody compared codes.
  notCompared,

  /// Nobody confirmed it, and it came later.
  nobody,

  /// Its person had left the group, and is in it again. See [HoldReturned].
  returned,
}

@immutable
class DirectDevice {
  const DirectDevice({
    required this.userId,
    required this.deviceKey,
    required this.trust,
    this.isMine = false,
    this.isThis = false,
    this.name = '',
  });

  final String userId;
  final String deviceKey;

  /// For the person's own devices, whether the own group approved them: [DirectTrust.verified]
  /// or [DirectTrust.nobody].
  final DirectTrust trust;
  final bool isMine;
  final bool isThis;

  /// Only for the person's own devices.
  final String name;

  @override
  bool operator ==(Object other) =>
      other is DirectDevice &&
      other.userId == userId &&
      other.deviceKey == deviceKey &&
      other.trust == trust;

  @override
  int get hashCode => Object.hash(userId, deviceKey, trust);
}

/// Everything on screen while two people compare their code.
typedef DirectCode = ({String name, String username, String code});

enum OwnDeviceState {
  /// It never asked, or the person started over without it.
  isNew,

  /// It waits to be let in. Ask the person whether it is theirs.
  waiting,

  /// It is in the own group, and the codes have to be compared.
  comparing,
  approved,

  /// Its sign-in has ended, and others still trust its key.
  ended,
}

@immutable
class OwnDevice {
  const OwnDevice({
    required this.sessionId,
    required this.name,
    required this.state,
    this.isThis = false,
    this.startedOver = false,
  });

  final String sessionId;
  final String name;
  final OwnDeviceState state;
  final bool isThis;

  /// Whether it went on alone, without being let in by this one.
  final bool startedOver;
}

enum DirectCopyState {
  /// The person can say whether that device gets the messages.
  offered,
  sending,

  /// That device can load the messages now, and the files follow.
  sendingFiles,

  /// That device can load them now.
  sent,
  receiving,
  received,

  /// Nothing of it came in. [DirectCopy.problem] says why.
  failed,

  /// The messages are here, but not all files. [DirectCopy.problem] says why.
  filesFailed,
}

/// The messages of the person on their way between this device and another one of theirs.
@immutable
class DirectCopy {
  const DirectCopy({
    required this.sessionId,
    required this.name,
    required this.state,
    this.part,
    this.messages = 0,
    this.files = 0,
    this.filesDone = 0,
    this.isWaiting = false,
    this.problem = '',
  });

  /// The other device.
  final String sessionId;
  final String name;
  final DirectCopyState state;

  /// How much is there, from 0 to 1. Null while that is not known.
  final double? part;

  /// How many this device didn't have.
  final int messages;

  /// How many files go along, or came so far.
  final int files;

  /// How many of them the server has or had.
  final int filesDone;

  /// Whether the next files wait until the other device took some from the server.
  final bool isWaiting;
  final String problem;
}

enum DirectBackupState {
  /// The server wasn't asked yet, or this device can't read private messages.
  unknown,
  off,
  on,

  /// Nothing is added until there is a new code, because someone else may have the key.
  needsNewCode,

  /// There is one, and this device can't open it without its code.
  locked,
}

/// The locked backup, as far as this device knows.
@immutable
class DirectBackup {
  const DirectBackup({
    required this.state,
    this.updatedAt,
    this.size = 0,
    this.part,
    this.problem = '',
    this.wasOpened = false,
    this.asks = false,
  });

  final DirectBackupState state;

  /// When something was last added, or null if there is nothing on the server.
  final DateTime? updatedAt;

  /// In bytes, as the server keeps it.
  final int size;

  /// How much of it came back so far, from 0 to 1. Null while nothing is brought back.
  final double? part;

  /// Why the last try to add something failed.
  final String problem;

  /// Whether it needs a new code because its old one was typed here.
  final bool wasOpened;

  /// Whether the person should be asked about it above the conversations.
  final bool asks;
}

/// What came back from the backup.
@immutable
class DirectRestored {
  const DirectRestored({required this.messages, this.newest});

  /// How many this device didn't have.
  final int messages;

  /// When the newest message in the backup was sent.
  final DateTime? newest;
}

/// A backup code that is shown once. Nothing stores it.
abstract interface class NewBackupCode {
  /// Eight groups of four.
  String get text;

  /// Whether [typed] is the group at [place], counted from 0.
  bool isGroup(int place, String typed);

  void dispose();
}

/// One thing in a conversation.
@immutable
sealed class DirectEntry {
  const DirectEntry(this.number, this.at);

  /// Its place in the conversation. News can share the number of the message it stands
  /// before.
  final int number;

  /// When the server got it.
  final DateTime at;
}

class DirectMessage extends DirectEntry {
  const DirectMessage(
    super.number,
    super.at, {
    required this.id,
    required this.authorId,
    this.body = '',
    this.replyTo,
    this.files = const [],
    this.voiceLength,
    this.reactions = const [],
    this.isEdited = false,
    this.saidAt,
  });

  final String id;

  /// From the conversation's keys, and not from the server.
  final String authorId;
  final String body;

  /// The id of the message that it answers.
  final String? replyTo;
  final List<SharedFile> files;

  /// For a voice message, which has one file.
  final Duration? voiceLength;
  final List<Reaction> reactions;
  final bool isEdited;

  /// The time on the sender's clock, if it is more than an hour off.
  final DateTime? saidAt;
}

/// Something that happened, or that is missing.
class DirectNews extends DirectEntry {
  const DirectNews(
    super.number,
    super.at,
    this.kind, {
    this.by,
    this.about = const [],
    this.name = '',
    this.until,
  });

  final DirectNewsKind kind;

  /// Whose device did it, from its signature. Null for the server.
  final String? by;

  /// The people it is about.
  final List<String> about;

  /// The new name of the group.
  final String name;

  /// The end of the time that [DirectNewsKind.gap] is about.
  final DateTime? until;
}

enum DirectNewsKind {
  /// [DirectNews.by] added [DirectNews.about].
  added,

  /// [DirectNews.by] took [DirectNews.about] out.
  takenOut,
  left,
  renamed,

  /// [DirectNews.about] may take people out from now on.
  runsGroup,

  /// Another device of [DirectNews.by] confirmed a new one of theirs.
  deviceConfirmed,

  /// [DirectNews.by] is on a new device that none of their devices confirmed.
  startedOver,

  /// The server ended the sign-in of a device of [DirectNews.about].
  deviceEnded,

  /// A message from [DirectNews.by] may be missing.
  missing,

  /// This device could not read anything from [DirectNews.at] until [DirectNews.until].
  gap,

  /// A message that this device can't open.
  unreadable,

  /// A message that needs a newer app.
  newerApp,

  /// The server erased a message.
  erased,

  /// This device came in here, and has nothing from before.
  noOlder,
}

enum OutgoingState {
  /// It goes out by itself.
  sending,

  /// There is no connection, or sending is held back.
  waiting,

  /// Trying again could help.
  failed,

  /// The server does not take it.
  refused,
}

abstract interface class DirectOutgoing {
  /// The id that the message will have.
  String get id;
  String get body;
  String? get replyTo;
  List<OutgoingFile> get files;
  DateTime get createdAt;
  OutgoingState get state;

  /// How much of [files] the server has, from 0 to 1, while they are on their way.
  double? get progress;
}

/// A message that someone else sent while this app was connected.
class DirectArrival {
  const DirectArrival(this.chat, this.message);

  final DirectChat chat;
  final DirectMessage message;
}

typedef DirectFound = ({DirectChat chat, DirectMessage message});
