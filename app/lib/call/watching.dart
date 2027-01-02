import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'call_access.dart';
import 'call_key_link.dart';
import 'call_service.dart' show CallException;
import 'picture_sizes.dart';
import 'pointing.dart';
import 'stream_details.dart';
import '../terminal/terminal_socket.dart';
import '../terminal/terminals.dart';
import 'watch_agreement.dart';

export 'picture_sizes.dart' show PictureChoice;
export 'pointing.dart';
export 'watch_agreement.dart' show WatchEnd, WatchPhase;

/// What watching needs from the Null9 server that the person is signed in to.
abstract interface class WatchServer {
  /// Everything from the server whose type starts with `watch_`.
  Stream<Map<String, Object?>> get messages;

  /// Fires when there is a new connection after one was lost, once the call has heard of it.
  Stream<void> get reconnections;

  /// Fires when [sharesOf] or [isInCall] may have changed.
  Stream<void> get presences;

  /// Says when [trustOf] may have changed.
  Listenable get trustChanges;

  /// Without a connection the message is lost.
  void send(Map<String, Object?> message);

  /// Our device keys on that server.
  CallDevices get devices;

  /// The name of this device: `<user id>:<session id>`.
  Future<String> identity();

  /// The groups of the shares of someone in a channel, as the server says.
  List<String> sharesOf(String channelId, String userId);

  /// The groups of the terminals that someone shows in a channel.
  List<String> terminalsOf(String channelId, String userId);

  /// Opens the connection of one of them, or of our own. Null if there is none right now.
  Future<TerminalSocket?> connectTerminal(String groupId);
  bool isInCall(String channelId, String userId);

  /// The streams in a channel by id, each with the group of its share.
  Map<String, String> streamsIn(String channelId);
  DeviceTrust trustOf(String userId, String deviceKey);
  String nameOf(String channelId, String userId);

  /// Asks for a connection that only receives shares. Null if there is none right now.
  Future<SharePlace?> askToWatch(String channelId);

  /// Asks for a connection that only sends this person's voice, to those who watch what this
  /// device shares there. Null if there is none right now. Throws a [CallException] if they
  /// may not speak there.
  Future<SharePlace?> askToSpeak(String channelId);
}

/// Watching shares, and who watches ours. See `docs/watch-keys.md`.
abstract interface class Watching {
  ValueListenable<WatchState> get state;

  /// The terminals of our call, which go the same way.
  Terminals get terminals;

  /// From now on, everything goes through [server]. Null ends all of it.
  void use(WatchServer? server);

  /// Opens what someone shares in a voice channel, also without being in its call. A
  /// person with several shares gets the next one that is not open, or the stream with
  /// [streamId].
  void watch(String channelId, String userId, {String? streamId});

  /// Whether someone shares something there that this device was not taken out of. The
  /// Null9 server decides who may ask for it.
  bool canWatch(String channelId, String userId);

  /// The same for one stream.
  bool canWatchStream(String channelId, String streamId);

  /// Asks once more for a share that has ended for us.
  void tryAgain(WatchedShare share);

  /// Shows a share in spite of the warning about the device that sends it.
  /// It is in [WatchPhase.asking] until then.
  void watchAnyway(WatchedShare share);

  /// Says which share matters most to the person, or none. When some have to pause for the
  /// voice of a call, that one is the last.
  void prefer(WatchedShare? share);

  /// Stops watching, or puts away the message about how it ended.
  void close(WatchedShare share);
  Widget pictureOf(WatchedShare share);

  /// Stops receiving the picture of a share, while its sound goes on. The person stays one
  /// of its viewers, and nobody is told.
  void closePicture(WatchedShare share);

  /// Receives the picture again after [closePicture].
  void openPicture(WatchedShare share);

  /// Stops watching every share of which only the sound is there.
  void stopListening();

  /// Measures a share while someone listens. It gives null while no picture comes in.
  Stream<StreamDetails?> detailsOf(WatchedShare share);

  /// Changes how loud the sound of a share is, for this device only. 1 is normal.
  void setVolume(WatchedShare share, double volume);

  /// Chooses how sharp the picture of a share is, for this device only. It counts where
  /// [WatchedShare.hasTwoSizes].
  void chooseSize(WatchedShare share, PictureChoice choice);

  /// Answers a question in [OwnShareState.questions].
  void answer(ShareDevice device, {required bool mayWatch});

  /// Keeps someone out of our share for as long as it goes on.
  void takeOut(String userId);

  /// Lets this viewer point at our share with a dot, and nobody else. Null ends it, or puts
  /// away the line about [OwnShareState.lostPointer].
  void letPoint(ShareDevice? viewer);

  /// The dot on what this device shares. Ask again after each change of [state].
  ValueListenable<PointedDot?> get ownDot;

  /// The dot on a share, this device's own too. Ask again after each change of [state].
  ValueListenable<PointedDot?> dotOf(WatchedShare share);

  /// Starts to send what the mouse does on the picture, after [PointingTurn.offered].
  void startPointing(WatchedShare share);

  /// Gives the pointing back, says no to it, or puts away the line about its end.
  void stopPointing(WatchedShare share);

  /// The mouse is at this place of the picture. Only for [PointingTurn.on].
  void point(WatchedShare share, PointedDot spot);

  /// The code to compare with a device that is in the same share, or null.
  String? personCode(ShareDevice device);
}

@immutable
class WatchState {
  const WatchState({this.own, this.watched = const []});

  /// What this device shares.
  final OwnShareState? own;

  /// What this device watches, in the order in which it was opened.
  final List<WatchedShare> watched;

  /// Whether the person listens to a share without its picture.
  bool get isListening => watched.any((one) => one.isOnlySound);

  // The same again tells nobody anything, and this is made anew several times a second.
  @override
  bool operator ==(Object other) =>
      other is WatchState &&
      other.own == own &&
      listEquals(other.watched, watched);
  @override
  int get hashCode => Object.hash(own, Object.hashAll(watched));
}

/// A device that shares or watches.
@immutable
class ShareDevice {
  const ShareDevice({
    required this.identity,
    required this.deviceKey,
    required this.name,
    required this.trust,
    this.isMe = false,
    this.isInCall = false,
  });

  /// `<user id>:<session id>`.
  final String identity;

  /// Its public key, as text.
  final String deviceKey;
  final String name;
  final DeviceTrust trust;
  final bool isMe;

  /// Whether they are in the call of that channel too. Otherwise they are only watching.
  final bool isInCall;

  String get userId => identity.split(':').first;

  (String, String, String, DeviceTrust, bool, bool) get _all =>
      (identity, deviceKey, name, trust, isMe, isInCall);
  @override
  bool operator ==(Object other) => other is ShareDevice && other._all == _all;
  @override
  int get hashCode => _all.hashCode;
}

@immutable
class OwnShareState {
  const OwnShareState({
    required this.channelId,
    this.viewers = const [],
    this.questions = const [],
    this.takingOut = const {},
    this.streamId,
    this.pointer,
    this.lostPointer,
    this.canPoint = const {},
    this.isDotOnScreen = false,
  });

  final String channelId;

  /// The only viewer who may point at it.
  final ShareDevice? pointer;

  /// Who might point and stopped watching, until the person puts that away.
  final ShareDevice? lostPointer;

  /// The [ShareDevice.identity] of each viewer whose app is new enough to point.
  final Set<String> canPoint;

  /// Whether the dot lies on the real screen. Otherwise only a preview has it.
  final bool isDotOnScreen;

  /// Everyone who can see it. The server can't leave anyone out of this list.
  final List<ShareDevice> viewers;

  /// Devices with a warning. They stay out until the person lets them in.
  final List<ShareDevice> questions;

  /// The ids of those who were taken out and are not gone yet.
  final Set<String> takingOut;

  /// Null for a share that belongs to the call.
  final String? streamId;

  @override
  bool operator ==(Object other) =>
      other is OwnShareState &&
      other.channelId == channelId &&
      other.streamId == streamId &&
      other.pointer == pointer &&
      other.lostPointer == lostPointer &&
      setEquals(other.canPoint, canPoint) &&
      other.isDotOnScreen == isDotOnScreen &&
      listEquals(other.viewers, viewers) &&
      listEquals(other.questions, questions) &&
      setEquals(other.takingOut, takingOut);
  @override
  int get hashCode => Object.hash(
    channelId,
    streamId,
    Object.hashAll(viewers),
    Object.hashAll(questions),
    Object.hashAllUnordered(takingOut),
    pointer,
    lostPointer,
    Object.hashAllUnordered(canPoint),
    isDotOnScreen,
  );
}

@immutable
class WatchedShare {
  const WatchedShare({
    required this.id,
    required this.channelId,
    required this.userId,
    required this.name,
    required this.phase,
    this.end,
    this.sharer,
    this.viewers = const [],
    this.hasPicture = false,
    this.hasSound = false,
    this.volume = 1,
    this.volumeBefore = 1,
    this.isPaused = false,
    this.isPictureClosed = false,
    this.hasTwoSizes = false,
    this.choice = PictureChoice.automatic,
    this.isPausedBySharer = false,
    this.streamId,
    this.pointer,
    this.turn = PointingTurn.none,
  });

  /// Tells it apart from others on this device, for as long as it is open.
  final int id;
  final String channelId;
  final String userId;

  /// Who shares.
  final String name;
  final WatchPhase phase;

  /// Why it ended. Null before that.
  final WatchEnd? end;
  final ShareDevice? sharer;

  /// Everyone who can see it, this device too.
  final List<ShareDevice> viewers;

  /// Whether there is a picture now, and it is encrypted.
  final bool hasPicture;

  /// Whether it comes with sound or the sharer's voice now, and that is encrypted.
  final bool hasSound;

  /// How loud that is on this device. 1 is normal.
  final double volume;

  /// The last [volume] that could be heard, to go back to after silence.
  final double volumeBefore;

  /// Whether the picture waits because the voice of the call would suffer from it. It
  /// comes back by itself.
  final bool isPaused;

  /// Whether the person closed the picture to have only the sound.
  final bool isPictureClosed;

  /// Whether only the sound is there, or comes back. A question or an end still needs the
  /// place of the picture.
  bool get isOnlySound =>
      isPictureClosed &&
      phase != WatchPhase.asking &&
      phase != WatchPhase.ended;

  /// Whether all of it that the person wants is there now, and encrypted.
  bool get isComplete => isPictureClosed ? hasSound : hasPicture;

  /// Whether the sharer stopped the picture for now, such as while they have the pause card
  /// up and this share can't carry it, or while their phone rings.
  final bool isPausedBySharer;

  /// Whether there is nothing to see, and the share goes on.
  bool get isResting => isPaused || isPausedBySharer;

  /// Whether the sharer sends a light picture next to the sharp one.
  final bool hasTwoSizes;

  /// Which of them this person wants.
  final PictureChoice choice;

  /// The stream that this is the picture of. Null for a share that belongs to a call.
  final String? streamId;

  /// The only viewer who may point at it, perhaps this device.
  final ShareDevice? pointer;

  /// What this device can do with pointing on it.
  final PointingTurn turn;

  (
    Object?,
    Object?,
    Object?,
    Object?,
    Object?,
    Object?,
    Object?,
    Object?,
    Object?,
    Object?,
    Object?,
    Object?,
    Object?,
    Object?,
    Object?,
    Object?,
    Object?,
    Object?,
    Object?,
  )
  get _all => (
    id,
    channelId,
    userId,
    name,
    phase,
    end,
    sharer,
    hasPicture,
    hasSound,
    volume,
    volumeBefore,
    isPaused,
    isPictureClosed,
    isPausedBySharer,
    hasTwoSizes,
    choice,
    streamId,
    pointer,
    turn,
  );
  @override
  bool operator ==(Object other) =>
      other is WatchedShare &&
      other._all == _all &&
      listEquals(other.viewers, viewers);
  @override
  int get hashCode => Object.hash(_all, Object.hashAll(viewers));
}
