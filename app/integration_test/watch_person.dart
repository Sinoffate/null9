/// People with the whole app but its screens, who share and watch.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart'
    show RemoteTrack, RemoteTrackPublication, Room, TrackType;
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_cameras.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/call/watching_shares.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../test/fake_voice.dart';
import 'test_server.dart';

Future<void> until(
  String what,
  bool Function() isTrue, [
  String Function()? seen,
  Duration patience = const Duration(seconds: 25),
]) async {
  final deadline = DateTime.now().add(patience);
  while (!isTrue()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting until $what. ${seen?.call() ?? ''}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Something that the media library counts about a track that arrives.
Future<num> countOf(RemoteTrack? track, String name) async {
  final reports = await track?.receiver?.getStats() ?? const [];
  return reports
              .where((report) => report.type == 'inbound-rtp')
              .firstOrNull
              ?.values[name]
          as num? ??
      0;
}

/// How much has come in over the whole connection that [track] belongs to.
Future<num> allBytes(RemoteTrack track) async {
  final reports = await track.receiver?.getStats() ?? const [];
  return reports
      .where((report) => report.type == 'transport')
      .map((report) => report.values['bytesReceived'] as num)
      .single;
}

/// Subscribes to everything of one kind in a room, as a changed app could, and gives the
/// first such track.
Future<RemoteTrack> force(Room room, TrackType kind) async {
  Iterable<RemoteTrackPublication> all() => room.remoteParticipants.values
      .expand((person) => person.trackPublications.values)
      .where((one) => one.kind == kind);
  await until('there is one', () => all().isNotEmpty);
  await all().first.subscribe();
  await until('it arrives', () => all().first.track != null);
  return all().first.track!;
}

Future<void> untilMoreThan(RemoteTrack track, String what, num before) async {
  for (var i = 0; i < 100; i++) {
    if (await countOf(track, what) > before) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  fail('$what stays at ${await countOf(track, what)}');
}

/// The share part with a made-up picture. Its README says how to build it.
final sharePart = Platform.environment['NULL9_SHARE_PART'];

/// A share part on a computer with NVENC, which encodes for so many seconds until the
/// processor takes over.
String cardFor(int seconds) => _partWithNvenc(
  '{ echo "\$first"; cat; } | ENCODED_FOR=$seconds "$sharePart"',
);

/// One that finds NVENC, but can't capture anything.
String cardThatFails() => _partWithNvenc('''
echo '{"is":"done","n":1}'
  echo '{"is":"ended","why":"cannot_capture"}'
''');

String _partWithNvenc(String start) {
  final folder = Directory.systemTemp.createTempSync();
  addTearDown(() => folder.deleteSync(recursive: true));
  final script = File('${folder.path}/part')
    ..writeAsStringSync('''
#!/bin/sh
read -r first
case "\$first" in
*'"encoders"'*)
  echo '{"is":"encoders","work":["nvenc"],"newer":[["nvenc","av1"]]}'
  echo '{"is":"done","n":1}'
  echo '{"is":"ended","why":"stopped"}'
  ;;
*)
  $start
  ;;
esac
''');
  Process.runSync('chmod', ['+x', script.path]);
  return script.path;
}

/// The connection to the Null9 server, which can lie and break.
class BreakableSocket implements LiveSocket {
  BreakableSocket(this._real) {
    _real.messages.listen(_messages.add, onDone: _messages.close);
  }

  final LiveSocket _real;
  final _messages = StreamController<String>();

  /// Acts as if the server had sent [message].
  void pretend(Map<String, Object?> message) =>
      _messages.add(jsonEncode(message));

  @override
  Stream<String> get messages => _messages.stream;
  @override
  int? get closeCode => _real.closeCode;
  @override
  void send(String message) => _real.send(message);
  @override
  void close() => _real.close();
}

/// One person with the whole app but its screens.
class WatchPerson {
  WatchPerson(this.session, this.service);

  BreakableSocket? socket;

  /// While this is false, there is no Null9 server for this person.
  bool hasServer = true;

  /// Starts the app for [made]. [onCard] is a share part for a graphics card's encoder.
  static Future<WatchPerson> start(
    TestPerson made, {
    bool withSharePart = false,
    String? onCard,
    WatchingShares? watching,
    CallCameras? cameras,
    VoiceSettings settings = const VoiceSettings(threshold: 0),
  }) async {
    // Only the app's own connection may speak for them.
    await made.disconnect();
    final service = onCard != null
        ? LiveKitCallService(
            sharePart: onCard,
            shareSupport: const ShareSupport(
              screens: true,
              windows: true,
              encodesOnCard: true,
            ),
          )
        : withSharePart
        ? LiveKitCallService(
            sharePart: sharePart,
            shareSupport: const ShareSupport(
              screens: true,
              windows: true,
              desktopAsks: true,
              desktopOffers: true,
            ),
          )
        : LiveKitCallService(watching: watching, cameras: cameras);
    final address = ServerAddress.parse('http://$testServer');
    final api = HttpNull9Api(address)..token = made.token;
    late final WatchPerson person;
    final session = Session(
      knownDevices: KnownDevices(null),
      triesNext: () => true,
      address: address,
      api: api,
      account: await api.me(),
      connectLive: () async {
        if (!person.hasServer) throw const SocketException('No server');
        return person.socket = BreakableSocket(
          await connectLive(address, made.token),
        );
      },
      voice: voiceFor(service, settings: settings),
      onEnded: (end) => fail('$end'),
    );
    person = WatchPerson(session, service);
    session.start();
    await until(
      'the app is connected',
      () => session.liveStatus.value.isConnected && session.server != null,
    );
    return person;
  }

  final Session session;
  final LiveKitCallService service;

  String get id => session.account.id;
  WatchingShares get watching => service.watching;
  OwnShareState? get own => watching.state.value.own;
  WatchedShare get watched => watching.state.value.watched.single;

  Future<void> join(String channel) => session.joinCall(
    session.server!.channels.firstWhere((one) => one.id == channel),
  );

  /// The sound that comes from the one other person in [room].
  RemoteTrack? soundOf(Room? room, {required bool isShare}) => room
      ?.remoteParticipants
      .values
      .expand((person) => person.audioTrackPublications)
      .where((one) => one.name.startsWith('watch-sound:') == isShare)
      .firstOrNull
      ?.track;

  /// The voice that [sharer] sends to viewers in [room], whether it was asked for or not.
  RemoteTrackPublication? voiceOf(Room? room, WatchPerson sharer) => room
      ?.remoteParticipants
      .values
      .where((person) => person.identity.startsWith('${sharer.id}:'))
      .where((person) => person.identity.endsWith(':voice:share'))
      .expand((person) => person.audioTrackPublications)
      .firstOrNull;

  Future<void> share({
    int? maxKbps,
    bool withSound = false,
    ShareFormat format = ShareFormat.h264,
  }) async {
    final source = (await service.shareSources()).first;
    await service.startShare(
      source,
      frameRate: 30,
      maxKbps: maxKbps,
      withSound: withSound,
      encoder: EncoderChoice(
        ShareEncoder.automatic,
        EncoderChoice.bestPreset,
        format,
      ),
    );
    await until(
      'the share is sent',
      () => service.state.value.shares.any((one) => one.isEncrypted),
      () => '${service.state.value.shareNotice}',
    );
  }

  Future<void> watch(WatchPerson sharer, String channel) async {
    // The server tells everyone about the share a moment after it starts.
    await until(
      'there is something to watch',
      () =>
          session.callers(channel)[sharer.id]?.watchGroups.isNotEmpty ?? false,
    );
    watching.watch(channel, sharer.id);
    await sees(sharer);
  }

  /// [sharer] lets this person point, and they start.
  Future<void> pointsFor(WatchPerson sharer) async {
    final me = sharer.own!.viewers.where((one) => one.userId == id).single;
    sharer.watching.letPoint(me);
    await until(
      'they may point',
      () => watched.turn == PointingTurn.offered,
      describe,
    );
    watching.startPointing(watched);
    expect(await dotArrives(sharer), isTrue);
  }

  /// Whether a dot of this person comes to [sharer], who keeps theirs for 3 seconds.
  Future<bool> dotArrives(WatchPerson sharer) async {
    for (var i = 0; i < 20; i++) {
      watching.point(watched, const PointedDot(0.5, 0.5));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (sharer.watching.ownDot.value != null) return true;
    }
    return false;
  }

  Future<void> sees(WatchPerson sharer) async {
    // No screen shows it here, and a picture that nobody sees stops coming in after a while.
    watching.place(watched.id, this, const Size(1920, 1080));
    await until('there is a picture', () => watched.hasPicture, describe);
    await expectPictures();
  }

  String describe() => watching.state.value.watched
      .map((one) => '${one.phase} ${one.end} ${one.hasPicture}')
      .join(', ');

  /// How many pictures of the share this person has decoded.
  Future<num> pictures() => incoming('framesDecoded');

  Future<num> incoming(String name) =>
      countOf(watching.trackOf(watched) as RemoteTrack?, name);

  /// Waits until this person sees something new.
  Future<void> expectPictures() async {
    var before = await pictures();
    for (var i = 0; i < 150; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final now = await pictures();
      if (now < before) before = now; // It comes over another connection now.
      if (now > before + 5) return;
    }
    fail('Nothing new arrives. ${describe()}');
  }

  Set<String> get viewersOfOwn => {
    for (final one in own?.viewers ?? const <ShareDevice>[]) one.userId,
  };
  Set<String> get viewersOfWatched => {
    for (final one in watched.viewers) one.userId,
  };
}
