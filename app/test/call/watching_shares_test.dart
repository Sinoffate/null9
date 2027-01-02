import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' show VideoTrack;
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/call/keys/whispers.dart';
import 'package:null9/call/kept_streams.dart';
import 'package:null9/call/received_shares.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/watch_agreement.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/call/watching_shares.dart';
import 'package:null9/pointing/screen_dot.dart';
import 'package:null9/terminal/terminal_socket.dart';

final _bytes = base64Encode([1, 2, 3]);
const _me = 'me:1';
const _ben = 'ben:1';

class _Device extends Fake implements CallDevice {
  @override
  CallDevice forCall() => _Device();
  @override
  Uint8List keyPackage() => Uint8List(3);
  @override
  void dispose() {}
}

class _Devices extends Fake implements CallDevices {
  @override
  Future<CallDevice> forCall(String identity) async => _Device();
}

/// A group that [_ben] shares in, or this device.
class _Group extends Fake implements ListenerGroup, SpeakerGroup {
  _Group(this.people);
  List<String> people;

  @override
  int epoch() => 1;
  @override
  Uint8List confirmationTag() => Uint8List(2);
  @override
  Uint8List mediaKey() => Uint8List(32);
  @override
  Uint8List soundKey() => Uint8List(32);
  @override
  Uint8List voiceKey() => Uint8List(32);
  @override
  Uint8List? takeGroupInfo() => Uint8List(4);
  @override
  Uint32List personCode({required String other}) =>
      other == _me ? throw CallKeyError.unusable : Uint32List(12)
        ..[0] = 7;
  @override
  List<CallMember> members() => [
    for (final (key, identity) in people.indexed)
      CallMember(identity: identity, deviceKey: Uint8List.fromList([key])),
  ];
  @override
  WhisperOffer offer({required String device, required List<int> keyPackage}) =>
      WhisperOffer(reference: Uint8List(1), deviceKey: Uint8List(1));
  @override
  void letIn({required List<int> reference}) {}
  @override
  CommitResult receiveCommit({required int epoch, required List<int> commit}) =>
      CommitResult.newEpoch;

  /// Who may point, and whether they can't at the moment.
  (String?, bool)? pointer;
  @override
  Uint8List letPoint({String? who, required bool rests}) {
    pointer = (who, rests);
    return Uint8List(6);
  }

  @override
  HeardPointing hear({required List<int> message}) => const HeardPointing(
    isDot: true,
    rests: false,
    spot: PointerSpot(x: 0.5, y: 0.5, pressed: false),
  );
  @override
  void stop() {}
}

/// The real screen of this device.
class _ScreenDot extends Fake implements ScreenDot {
  bool isInSight = true;
  final shown = <SharedPlace>[];
  PointedDot? dot;
  @override
  Future<bool> show(SharedPlace place, PointedDot dot, String name) async {
    shown.add(place);
    this.dot = dot;
    return isInSight;
  }

  @override
  Future<void> hide() async {}
}

class _Server implements WatchServer {
  final fromServer = StreamController<Map<String, Object?>>.broadcast(
    sync: true,
  );
  final back = StreamController<void>.broadcast(sync: true);
  final present = StreamController<void>.broadcast(sync: true);
  final trust = ValueNotifier(DeviceTrust.notVerified);
  final sent = <Object?>[];
  Map<String, List<String>> shares = {
    'ben': ['g'],
  };
  Map<String, String> streams = {};
  bool isDown = false;

  @override
  Stream<Map<String, Object?>> get messages => fromServer.stream;
  @override
  Stream<void> get reconnections => back.stream;
  @override
  Stream<void> get presences => present.stream;
  @override
  Listenable get trustChanges => trust;
  @override
  void send(Map<String, Object?> message) {
    sent.add(message['type']);
    if (message['type'] == 'watch_ask') asked.add(message['formats']);
  }

  /// The formats that each question named.
  final asked = <Object?>[];
  @override
  CallDevices get devices => _Devices();
  @override
  Future<String> identity() async => isDown ? throw StateError('no') : _me;
  @override
  List<String> sharesOf(String channelId, String userId) =>
      shares[userId] ?? const [];
  @override
  List<String> terminalsOf(String channelId, String userId) => const [];
  @override
  Future<TerminalSocket?> connectTerminal(String groupId) async => null;
  @override
  Map<String, String> streamsIn(String channelId) => streams;
  @override
  bool isInCall(String channelId, String userId) => userId == 'ben';
  @override
  DeviceTrust trustOf(String userId, String deviceKey) => trust.value;
  @override
  String nameOf(String channelId, String userId) => userId.toUpperCase();
  @override
  Future<SharePlace?> askToWatch(String channelId) async => null;
  @override
  Future<SharePlace?> askToSpeak(String channelId) async => null;
}

class _Picture extends Fake implements VideoTrack {}

class _Receiver implements ShareConnection {
  List<Watch> watches = const [];
  bool isClosed = false;
  VideoTrack? picture;

  /// Which shares rested at the last update, because only that reaches the media server.
  List<bool> resting = const [];

  @override
  void update(Iterable<Watch> watches) {
    this.watches = [...watches];
    resting = [for (final one in watches) one.isResting];
  }

  @override
  VideoTrack? trackOf(Watch watch) =>
      _has(watch) && !watch.isPictureClosed ? picture : null;
  bool _has(Watch watch) => watches.contains(watch) && watch.mayReceive;
  bool isHeldBack = false;
  @override
  bool isPaused(Watch watch) => watches.contains(watch) && isHeldBack;
  @override
  bool hasSound(Watch watch) => _has(watch) && isLoud;
  bool isLoud = false;

  bool inTwoSizes = false;
  @override
  bool hasTwoSizes(Watch watch) => trackOf(watch) != null && inTwoSizes;
  bool isLight = false;
  @override
  bool canGoLight(Watch watch) =>
      hasTwoSizes(watch) && watch.choice == PictureChoice.automatic && !isLight;
  int sizesAsked = 0;
  @override
  void applySizes() => sizesAsked++;

  /// The volume of each share when it was last asked for.
  List<double> volumes = const [];
  @override
  void applyVolumes() => volumes = [for (final one in watches) one.volume];
  @override
  KeptNow? keptOf(Watch watch) => watch.isKept
      ? (bytes: 5, pictures: 1, length: Duration.zero, samples: 0)
      : null;
  @override
  Future<void> close() async => isClosed = true;
}

class _Call implements CurrentCall {
  _Call(this.channelId);
  @override
  final String channelId;
  @override
  List<int>? serverKey = [9];
  @override
  Map<String, String> deviceKeys = {
    _me: base64Encode([1]),
    _ben: base64Encode([0]),
  };
  @override
  _Receiver receiver = _Receiver();
}

void main() {
  late _Server server;
  late WatchingShares watching;
  late _Group ownGroup;
  late _ScreenDot screen;
  late Map<String, _Receiver> alone;
  late void Function() pictureChanged;

  /// What the pictures count together.
  late ({int received, int lost}) packets;

  /// Runs a test on a clock that only moves when told to.
  void testWatching(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        server = _Server();
        alone = {};
        packets = (received: 0, lost: 0);
        watching = WatchingShares(
          loadLibrary: () async {},
          screenDot: screen = _ScreenDot(),
          count: (_) async => packets,
          connect: (channelId, _, onChanged) {
            pictureChanged = onChanged;
            return alone[channelId] = _Receiver();
          },
          makeAgreement: (host, onChanged) => WatchAgreement(
            host: host,
            onChanged: onChanged,
            create: ({
              required device,
              required groupId,
              required serverKey,
              required channelId,
            }) => ownGroup = _Group([_me, 'cleo:1']),
            join: ({
              required device,
              required groupId,
              required serverKey,
              required channelId,
              required sharer,
              required epoch,
              required confirmationTag,
              required welcome,
            }) => _Group([sharer, _me, 'cleo:1']),
          ),
        )..use(server);
        await body(tester);
        watching.use(null);
        await tester.pump();
      });

  WatchedShare shown() => watching.state.value.watched.single;

  void say(String type, [Map<String, Object?> more = const {}]) =>
      server.fromServer.add({'type': type, 'group_id': 'g', ...more});

  void welcome() => say('watch_welcome', {
    'epoch': 1,
    'confirmation_tag': _bytes,
    'welcome': _bytes,
    'sharer': _ben,
    'server_key': base64Encode([9]),
  });

  Future<void> open(WidgetTester tester) async {
    watching.watch('here', 'ben');
    await tester.pump();
    welcome();
    say('watch_sending', {'epoch': 1});
  }

  testWatching('watches without being in the call', (tester) async {
    watching.watch('here', 'ben');
    expect((shown().phase, shown().name), (WatchPhase.checking, 'BEN'));
    await tester.pump();
    expect(server.sent, ['watch_ask']);
    // The server has no place for us before we are in the group.
    expect(alone, isEmpty);
    welcome();
    expect(alone.keys, ['here']);
    expect(shown().hasPicture, isFalse);
    say('watch_sending', {'epoch': 1});
    alone['here']!.picture = _Picture();
    pictureChanged();
    expect((shown().phase, shown().hasPicture), (WatchPhase.watching, true));
    expect([for (final one in shown().viewers) one.name], ['ME', 'CLEO']);
    expect([for (final one in shown().viewers) one.isMe], [true, false]);
    expect((shown().sharer!.name, shown().sharer!.isInCall), ('BEN', true));

    watching.close(shown());
    expect(server.sent.last, 'watch_leave');
    expect(alone['here']!.isClosed, isTrue);
    expect(watching.state.value.watched, isEmpty);
  });

  /// Shares while Cleo, whose app can point, watches.
  Future<SharedWatch> share(WidgetTester tester) async {
    watching.useCall(_Call('here'));
    await watching.prepare();
    final shared = watching.share('here')!;
    final id = {'group_id': shared.group!.groupId};
    say('watch_started', id);
    say('watch_offer', {
      ...id,
      'device': 'cleo:1',
      'key_package': _bytes,
      'formats': <Object?>[],
      'points': true,
    });
    say('watch_commit', {
      ...id,
      'epoch': 1,
      'commit': _bytes,
      'proposals': <Object?>[],
    });
    return shared;
  }

  testWatching('a share that begins covered lets nobody point yet', (
    tester,
  ) async {
    watching.restPointing(rests: true);
    final shared = await share(tester);
    shared.letPoint('cleo:1');
    expect(ownGroup.pointer, ('cleo:1', true));
    watching.restPointing(rests: false);
    expect(ownGroup.pointer, ('cleo:1', false));
  });

  testWatching('the preview has the dot while the real screen can not', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      const place = (id: 5, isWindow: true);
      watching.sharedPlace = place;
      final shared = await share(tester);
      shared.letPoint('cleo:1');
      Future<bool> point() async {
        say('watch_pointing', {
          'group_id': shared.group!.groupId,
          'message': _bytes,
        });
        await tester.pump();
        return watching.state.value.own!.isDotOnScreen;
      }

      expect(await point(), isTrue);
      expect(screen.shown, [place]);
      screen.isInSight = false;
      shared.dot.clear();
      expect(await point(), isFalse);
      // The window is back.
      screen.isInSight = true;
      shared.dot.clear();
      expect(await point(), isTrue);

      // Viewers see only a part, and then an enlarged one.
      watching.dotArea = const Rect.fromLTRB(0.5, 0, 1, 0.5);
      expect(await point(), isTrue);
      final (:x, :y) = (x: screen.dot!.x, y: screen.dot!.y);
      final sent = shared.dot.value!;
      expect((x, y), (0.5 + sent.x / 2, sent.y / 2));
      final before = screen.shown.length;
      watching.dotArea = null;
      expect(await point(), isFalse);
      expect(screen.shown, hasLength(before));
      watching.dotArea = PointedDot.everything;
      expect(await point(), isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWatching('asks for another format as soon as H.265 is off', (
    tester,
  ) async {
    addTearDown(() => ShareFormat.h265Played.value = false);
    ShareFormat.h265Played.value = true;
    await open(tester);
    expect(server.asked.single, contains('h265'));
    ShareFormat.h265Played.value = false;
    expect(server.asked, hasLength(2));
    expect(server.asked.last ?? const <Object?>[], isNot(contains('h265')));
    // So the H.265 that still comes in is gone, and the next picture is another track.
    expect(alone['here']!.isClosed, isTrue);
    welcome();
    say('watch_sending', {'epoch': 1});
    expect(shown().phase, WatchPhase.watching);
  });

  testWatching('keeps the last seconds of a share only when asked', (
    tester,
  ) async {
    await open(tester);
    bool isKept() => alone['here']!.watches.single.isKept;
    expect(isKept(), isFalse);
    watching.keep(shown(), isKept: true);
    expect(isKept(), isTrue);
    expect(watching.keptOf(shown()), (
      bytes: 5,
      pictures: 1,
      length: Duration.zero,
      samples: 0,
    ));
    watching.keep(shown(), isKept: false);
    expect(isKept(), isFalse);
    expect(watching.keptOf(shown()), isNull);
  });

  testWatching('watches a stream of someone who is not in the call', (
    tester,
  ) async {
    server
      ..shares = {}
      ..streams = {'hills': 'g', 'other': 'h'};
    expect(watching.canWatchStream('here', 'gone'), isFalse);
    expect(watching.canWatchStream('here', 'hills'), isTrue);
    watching.watch('here', 'ben', streamId: 'hills');
    await tester.pump();
    welcome();
    expect(shown().streamId, 'hills');
    expect(shown().phase, WatchPhase.watching);
  });

  testWatching('finds out that a share is a stream', (tester) async {
    server.streams = {'hills': 'g'};
    await open(tester);
    expect(shown().streamId, 'hills');
  });

  testWatching('says when the sharer paused the picture', (tester) async {
    await open(tester);
    final there = alone['here']!..picture = _Picture();
    pictureChanged();
    expect((shown().isPausedBySharer, shown().isResting), (false, false));
    there.isHeldBack = true;
    pictureChanged();
    expect((shown().isPausedBySharer, shown().isResting), (true, true));
    there.isHeldBack = false;
    pictureChanged();
    expect(shown().isResting, isFalse);
  });

  testWatching('says when there is sound, and keeps its volume', (
    tester,
  ) async {
    await open(tester);
    var changes = 0;
    void count() => changes++;
    watching.state.addListener(count);
    addTearDown(() => watching.state.removeListener(count));
    final there = alone['here']!..picture = _Picture();
    pictureChanged();
    expect((shown().hasSound, shown().volume, changes), (false, 1, 1));
    there.isLoud = true;
    pictureChanged();
    expect((shown().hasSound, changes), (true, 2));

    watching.setVolume(shown(), 0.5);
    expect((shown().volume, changes), (0.5, 3));
    expect(there.volumes, [0.5]);
    // Also over another connection, and for what they share next.
    final call = _Call('here');
    watching.useCall(call);
    expect(call.receiver.watches.single.volume, 0.5);
    watching.close(shown());
    server.shares['ben'] = ['g2'];
    watching.watch('here', 'ben');
    expect(shown().volume, 0.5);
    // Silence never makes it forget how loud it was.
    watching.setVolume(shown(), 0);
    expect((shown().volume, shown().volumeBefore), (0, 0.5));
  });

  testWatching('closes the picture, and the sound goes on', (tester) async {
    await open(tester);
    final there = alone['here']!
      ..picture = _Picture()
      ..isLoud = true;
    pictureChanged();
    final viewers = shown().viewers;
    server.sent.clear();

    watching.closePicture(shown());
    expect((shown().hasPicture, shown().hasSound), (false, true));
    expect((shown().isOnlySound, shown().isComplete), (true, true));
    expect(watching.state.value.isListening, isTrue);
    expect(there.watches.single.isPictureClosed, isTrue);
    // We stay a viewer, and the server hears nothing.
    expect(shown().viewers, viewers);
    expect(server.sent, isEmpty);
    expect(there.isClosed, isFalse);

    // Also over the connection of a call.
    final call = _Call('here');
    call.receiver
      ..picture = _Picture()
      ..isLoud = true;
    watching.useCall(call);
    expect((shown().hasPicture, shown().hasSound), (false, true));

    watching.openPicture(shown());
    expect((shown().hasPicture, shown().hasSound), (true, true));
    expect(watching.state.value.isListening, isFalse);
    expect(server.sent, isEmpty);

    // "Stop" in the notification of a phone.
    watching.stopListening();
    expect(watching.state.value.watched, hasLength(1));
    watching.closePicture(shown());
    watching.stopListening();
    expect(watching.state.value.watched, isEmpty);
    expect(server.sent, ['watch_leave']);
  });

  testWatching('uses the connection of the call, and goes on after it', (
    tester,
  ) async {
    final call = _Call('here');
    watching.useCall(call);
    await open(tester);
    expect(alone, isEmpty);
    expect(call.receiver.watches, hasLength(1));
    // In the group of the call, and not only as the server says.
    expect(shown().viewers.last.isInCall, isFalse);

    watching.useCall(null);
    expect(alone['here']!.watches, hasLength(1));
    expect(shown().phase, WatchPhase.watching);

    watching.useCall(_Call('here'));
    expect(alone['here']!.isClosed, isTrue);
    expect(server.sent, isNot(contains('watch_leave')));
  });

  testWatching('hears a sharer in the call only through the call', (
    tester,
  ) async {
    await open(tester);
    bool isHeard() => alone['here']!.watches.single.isHeardInCall;
    expect(isHeard(), isFalse);
    // Also while the picture comes over a connection of its own.
    final call = _Call('elsewhere');
    watching.useCall(call);
    expect(isHeard(), isTrue);
    // The server can list them, but that gives nobody their voice.
    call.deviceKeys = {
      _me: base64Encode([1]),
    };
    watching.callChanged();
    expect(isHeard(), isFalse);
    call.deviceKeys = {
      _ben: base64Encode([5]),
    };
    watching.callChanged();
    expect(isHeard(), isFalse);
    watching.useCall(null);
    expect(isHeard(), isFalse);
  });

  testWatching('watches in one channel during a call in another', (
    tester,
  ) async {
    final call = _Call('elsewhere');
    watching.useCall(call);
    await open(tester);
    expect(alone['here']!.watches, hasLength(1));
    expect(call.receiver.watches, isEmpty);
  });

  testWatching('pauses the picture when the voice of another call suffers', (
    tester,
  ) async {
    var (now, received, lost) = (Duration.zero, 0, 0);
    void hear(int looks, {required int losing}) {
      for (var i = 0; i < looks; i++) {
        now += const Duration(seconds: 2);
        received += 100 - losing;
        lost += losing;
        watching.lookAtVoice(
          now: now,
          delay: const Duration(milliseconds: 30),
          received: received,
          lost: lost,
        );
      }
    }

    watching.useCall(_Call('elsewhere'));
    await open(tester);
    final there = alone['here']!..picture = _Picture();
    pictureChanged();
    hear(3, losing: 0);
    expect((shown().hasPicture, shown().isPaused), (true, false));
    hear(2, losing: 30);
    expect(there.watches, isEmpty);
    expect((shown().hasPicture, shown().isPaused), (false, true));
    // We stay in the list of viewers all the while.
    expect(there.isClosed, isFalse);
    expect(server.sent, isNot(contains('watch_leave')));
    hear(8, losing: 0);
    expect(there.watches, hasLength(1));
    expect((shown().hasPicture, shown().isPaused), (true, false));

    // Without its picture there is nothing to pause, and the sound must not.
    watching.closePicture(shown());
    hear(4, losing: 30);
    expect(there.watches, hasLength(1));
    expect(shown().isPaused, isFalse);
    hear(2, losing: 0);
    watching.openPicture(shown());

    // In the same call, the connection itself puts the voice first.
    hear(2, losing: 30);
    expect(shown().isPaused, isTrue);
    final here = _Call('here');
    watching.useCall(here);
    expect(here.receiver.watches, hasLength(1));
    expect(shown().isPaused, isFalse);
  });

  testWatching('takes the light size before it pauses', (tester) async {
    var (now, received, lost) = (Duration.zero, 0, 0);
    void hear(int looks, {required int losing}) {
      for (var i = 0; i < looks; i++) {
        now += const Duration(seconds: 2);
        received += 100 - losing;
        lost += losing;
        watching.lookAtVoice(
          now: now,
          delay: const Duration(milliseconds: 30),
          received: received,
          lost: lost,
        );
      }
    }

    watching.useCall(_Call('elsewhere'));
    await open(tester);
    final there = alone['here']!
      ..picture = _Picture()
      ..inTwoSizes = true;
    pictureChanged();
    expect(shown().hasTwoSizes, isTrue);
    final watch = there.watches.single;
    hear(3, losing: 0);
    expect(watch.mustSave, isFalse);
    hear(2, losing: 30);
    expect((watch.mustSave, shown().isPaused), (true, false));
    hear(2, losing: 30);
    expect(shown().isPaused, isTrue);
    hear(8, losing: 0);
    expect((watch.mustSave, shown().isPaused), (true, false));
    hear(8, losing: 0);
    expect(watch.mustSave, isFalse);

    // One that is small on the screen is light already, so nothing waits for that.
    there.isLight = true;
    hear(2, losing: 30);
    expect(shown().isPaused, isTrue);
    there.isLight = false;
    for (var i = 0; i < 40 && (watch.mustSave || shown().isPaused); i++) {
      hear(1, losing: 0);
    }
    expect((watch.mustSave, shown().isPaused), (false, false));

    // Someone who chose a size keeps it, so there is nothing to save.
    watching.chooseSize(shown(), PictureChoice.light);
    expect(watch.choice, PictureChoice.light);
    expect(shown().choice, PictureChoice.light);
    expect(there.sizesAsked, greaterThan(0));
    hear(2, losing: 30);
    expect(shown().isPaused, isTrue);
  });

  testWatching('pauses some of several, and the preferred one last', (
    tester,
  ) async {
    server.shares = {
      'ben': ['g', 'g2', 'g3'],
    };
    final call = _Call('here');
    watching.useCall(call);
    for (final id in ['g', 'g2', 'g3']) {
      watching.watch('here', 'ben');
      await tester.pump();
      for (final (type, more) in [
        (
          'watch_welcome',
          {
            'confirmation_tag': _bytes,
            'welcome': _bytes,
            'sharer': _ben,
            'server_key': base64Encode([9]),
          },
        ),
        ('watch_sending', <String, Object?>{}),
      ]) {
        server.fromServer.add({
          'type': type,
          'group_id': id,
          'epoch': 1,
          ...more,
        });
      }
    }
    List<bool> paused() => [
      for (final one in watching.state.value.watched) one.isPaused,
    ];
    expect(call.receiver.watches, hasLength(3));

    var (now, received, lost) = (Duration.zero, 0, 0);
    void hear(int looks, {required int losing}) {
      for (var i = 0; i < looks; i++) {
        now += const Duration(seconds: 2);
        received += 100 - losing;
        lost += losing;
        watching.lookAtVoice(
          now: now,
          delay: const Duration(milliseconds: 30),
          received: received,
          lost: lost,
        );
      }
    }

    hear(3, losing: 0);
    hear(2, losing: 30);
    expect(paused(), [false, false, true]);
    expect(call.receiver.watches, hasLength(2));
    // The large one takes the place of another at once.
    watching.prefer(watching.state.value.watched.last);
    expect(paused(), [false, true, false]);
    hear(2, losing: 30);
    // The first one of the call never pauses.
    expect(paused(), [true, true, false]);
    hear(4, losing: 30);
    expect(paused(), [true, true, false]);
    expect(server.sent, isNot(contains('watch_leave')));
    watching.close(watching.state.value.watched.last);
    expect(paused(), [false, true]);
    watching.useCall(null);
    expect(paused(), [false, false]);
  });

  Future<void> openThree(WidgetTester tester) async {
    server.shares = {
      'ben': ['g', 'g2', 'g3'],
    };
    for (final id in ['g', 'g2', 'g3']) {
      watching.watch('here', 'ben');
      await tester.pump();
      for (final (type, more) in [
        (
          'watch_welcome',
          {
            'confirmation_tag': _bytes,
            'welcome': _bytes,
            'sharer': _ben,
            'server_key': base64Encode([9]),
          },
        ),
        ('watch_sending', <String, Object?>{}),
      ]) {
        server.fromServer.add({
          'type': type,
          'group_id': id,
          'epoch': 1,
          ...more,
        });
      }
    }
    alone['here']?.picture = _Picture();
    pictureChanged();
  }

  testWatching('lets a picture rest a while after it left the screen', (
    tester,
  ) async {
    await openThree(tester);
    final [first, second, third] = watching.state.value.watched;
    List<bool> resting() => [
      for (final one in alone['here']!.watches) one.isResting,
    ];
    final (tile, window) = (Object(), Object());
    watching
      ..place(first.id, tile, const Size(1280, 720))
      ..place(first.id, window, const Size(320, 900))
      ..place(second.id, tile, const Size(320, 180));
    expect(alone['here']!.watches.first.shownSize, const Size(1280, 900));
    await tester.pump(const Duration(seconds: 6));
    expect(resting(), [false, false, true]);
    // Gone for a moment is not gone.
    watching.place(second.id, tile, null);
    await tester.pump(const Duration(seconds: 4));
    watching.place(second.id, tile, const Size(320, 180));
    await tester.pump(const Duration(seconds: 6));
    expect(resting(), [false, false, true]);
    // One of its two places is enough.
    watching.place(first.id, tile, null);
    await tester.pump(const Duration(seconds: 6));
    expect(resting(), [false, false, true]);
    watching.place(first.id, window, null);
    expect(alone['here']!.watches.first.shownSize, isNull);
    await tester.pump(const Duration(seconds: 6));
    expect(resting(), [true, false, true]);
    // We stay a viewer, and it is there at once.
    expect(server.sent, isNot(contains('watch_leave')));
    expect(watching.state.value.watched.last.hasPicture, isTrue);
    watching.place(third.id, tile, const Size(320, 180));
    expect(resting(), [true, false, false]);
  });

  testWatching('lets every picture rest while the app is off the screen', (
    tester,
  ) async {
    await openThree(tester);
    final [first, second, _] = watching.state.value.watched;
    List<bool> resting() => alone['here']!.resting;
    watching
      ..place(first.id, 'tile', const Size(1280, 720))
      ..place(second.id, 'tile', const Size(320, 180));
    await tester.pump(const Duration(seconds: 6));
    expect(resting(), [false, false, true]);
    // A look at another app is over soon.
    watching.isOffScreen = true;
    await tester.pump(const Duration(seconds: 4));
    watching.isOffScreen = false;
    await tester.pump(const Duration(seconds: 6));
    expect(resting(), [false, false, true]);
    watching.isOffScreen = true;
    await tester.pump(const Duration(seconds: 6));
    expect(resting(), [true, true, true]);
    expect(server.sent, isNot(contains('watch_leave')));
    // One that was closed meanwhile does not wake up with the others.
    watching.place(second.id, 'tile', null);
    expect(resting(), [true, true, true]);
    watching.isOffScreen = false;
    expect(resting(), [false, true, true]);
  });

  testWatching('a closed picture does not rest, and comes back awake', (
    tester,
  ) async {
    watching.isOffScreen = true;
    await open(tester);
    final here = alone['here']!
      ..picture = _Picture()
      ..isLoud = true;
    pictureChanged();
    await tester.pump(const Duration(seconds: 6));
    expect(here.resting, [true]);
    watching.closePicture(shown());
    expect(here.watches.single.isResting, isFalse);
    expect((shown().isOnlySound, shown().isComplete), (true, true));
    await tester.pump(const Duration(seconds: 6));
    expect(here.watches.single.isResting, isFalse);
    watching.isOffScreen = false;
    watching.openPicture(shown());
    watching.place(shown().id, 'tile', const Size(320, 180));
    await tester.pump(const Duration(seconds: 6));
    expect((shown().hasPicture, here.watches.single.isResting), (true, false));
  });

  testWatching('a picture that first comes off the screen rests too', (
    tester,
  ) async {
    watching.isOffScreen = true;
    await open(tester);
    final here = alone['here']!;
    watching.place(
      watching.state.value.watched.single.id,
      'tile',
      const Size(320, 180),
    );
    await tester.pump(const Duration(seconds: 6));
    expect(here.watches.single.isResting, isFalse);
    here.picture = _Picture();
    pictureChanged();
    await tester.pump(const Duration(seconds: 6));
    expect(here.resting, [true]);
  });

  testWatching('a share that is kept for clips never rests', (tester) async {
    await open(tester);
    final here = alone['here']!..picture = _Picture();
    pictureChanged();
    await tester.pump(const Duration(seconds: 6));
    expect(here.resting, [true]);
    final share = watching.state.value.watched.single;
    watching.keep(share, isKept: true);
    expect(here.resting, [false]);
    await tester.pump(const Duration(seconds: 6));
    expect(here.resting, [false]);
    watching.isOffScreen = true;
    await tester.pump(const Duration(seconds: 6));
    expect(here.resting, [false]);
    watching.isOffScreen = false;
    watching.keep(share, isKept: false);
    await tester.pump(const Duration(seconds: 6));
    expect(here.resting, [true]);
  });

  testWatching('a resting share that lost its picture comes in again', (
    tester,
  ) async {
    await open(tester);
    final here = alone['here']!..picture = _Picture();
    pictureChanged();
    await tester.pump(const Duration(seconds: 6));
    expect(here.watches.single.isResting, isTrue);
    here.picture = null;
    pictureChanged();
    expect(here.watches.single.isResting, isFalse);
  });

  testWatching('pauses pictures without a call when too much arrives', (
    tester,
  ) async {
    await openThree(tester);
    final shares = watching.state.value.watched;
    for (final one in shares) {
      watching.place(one.id, one, const Size(320, 180));
    }
    List<bool> paused() => [
      for (final one in watching.state.value.watched) one.isPaused,
    ];
    Future<void> arrive(int looks, {required int losing}) async {
      for (var i = 0; i < looks; i++) {
        packets = (
          received: packets.received + 1000 - losing,
          lost: packets.lost + losing,
        );
        await tester.pump(const Duration(seconds: 2));
      }
    }

    await arrive(4, losing: 0);
    expect(paused(), [false, false, false]);
    await arrive(2, losing: 200);
    expect(paused(), [false, false, true]);
    await arrive(2, losing: 200);
    expect(paused(), [false, true, true]);
    // The one that matters most always stays.
    await arrive(4, losing: 200);
    expect(paused(), [false, true, true]);
    watching.prefer(shares.last);
    expect(paused(), [true, true, false]);
    await arrive(40, losing: 0);
    expect(paused(), [false, false, false]);
  });

  testWatching('closes a share that is over by itself, after a while', (
    tester,
  ) async {
    await open(tester);
    say('watch_ended', {'reason': 'over'});
    expect((shown().phase, shown().end), (WatchPhase.ended, WatchEnd.over));
    await tester.pump(const Duration(seconds: 9));
    expect(watching.state.value.watched, hasLength(1));
    await tester.pump(const Duration(seconds: 2));
    expect(watching.state.value.watched, isEmpty);
  });

  testWatching('offers nothing more of a share that took us out', (
    tester,
  ) async {
    expect(watching.canWatch('here', 'ben'), isTrue);
    expect(watching.canWatch('here', 'cleo'), isFalse);
    await open(tester);
    say('watch_ended', {'reason': 'taken_out'});
    expect(shown().end, WatchEnd.takenOut);
    expect(watching.canWatch('here', 'ben'), isFalse);
    watching.close(shown());
    expect(watching.canWatch('here', 'ben'), isFalse);
    server.shares['ben'] = ['g2'];
    expect(watching.canWatch('here', 'ben'), isTrue);
  });

  testWatching('says the same thing only once', (tester) async {
    await open(tester);
    var changes = 0;
    watching.state.addListener(() => changes++);
    watching.pictureChanged();
    server.present.add(null);
    expect(changes, 0);
  });

  testWatching('leaves the media server while it asks for keys again', (
    tester,
  ) async {
    await open(tester);
    final first = alone['here']!;
    say('watch_refused', {'about': 'watch_resume', 'code': 'stale'});
    expect(first.isClosed, isTrue);
    expect(shown().phase, WatchPhase.reconnecting);
    welcome();
    expect(alone['here'], isNot(first));
  });

  testWatching('says why it ended until that is put away', (tester) async {
    await open(tester);
    say('watch_ended', {'reason': 'taken_out'});
    expect((shown().phase, shown().end), (WatchPhase.ended, WatchEnd.takenOut));
    watching.tryAgain(shown());
    await tester.pump();
    expect(shown().phase, WatchPhase.checking);
    watching.close(shown());
    expect(watching.state.value.watched, isEmpty);
  });

  testWatching('can try again when nothing worked', (tester) async {
    server.isDown = true;
    watching.watch('here', 'ben');
    await tester.pump();
    expect(shown().end, WatchEnd.notAvailable);
    server
      ..isDown = false
      ..shares = {};
    watching.tryAgain(shown());
    await tester.pump();
    expect(shown().end, WatchEnd.notAvailable);
    server.shares = {
      'ben': ['g'],
    };
    watching.tryAgain(shown());
    await tester.pump();
    expect((shown().phase, shown().end), (WatchPhase.checking, null));
  });

  testWatching('opens the next share of a person, and none twice', (
    tester,
  ) async {
    server.shares = {
      'ben': ['g', 'h'],
    };
    for (var i = 0; i < 3; i++) {
      watching.watch('here', 'ben');
    }
    await tester.pump();
    expect(watching.state.value.watched, hasLength(2));
    expect(server.sent, ['watch_ask', 'watch_ask']);
  });

  testWatching('stops at once when it is closed while it gets ready', (
    tester,
  ) async {
    watching.watch('here', 'ben');
    watching.close(shown());
    await tester.pump();
    expect(server.sent, isEmpty);
  });

  testWatching('asks before it shows a device with a warning', (tester) async {
    server.trust.value = DeviceTrust.otherDevice;
    await open(tester);
    expect(shown().phase, WatchPhase.asking);
    expect(shown().sharer!.trust, DeviceTrust.otherDevice);
    watching.watchAnyway(shown());
    expect(shown().phase, WatchPhase.watching);
  });

  testWatching('has a code to compare with each device but our own', (
    tester,
  ) async {
    await open(tester);
    final code = watching.personCode(shown().sharer!);
    expect(code, startsWith('00007 00000'));
    expect(watching.personCode(shown().viewers.last), isNotNull);
    expect(watching.personCode(shown().viewers.first), isNull);
  });

  testWatching('shows who watches our own share', (tester) async {
    watching.useCall(_Call('here'));
    await watching.prepare();
    var changes = 0;
    watching.onKeysChanged = () => changes++;
    final share = watching.share('here')!;
    expect(changes, 1);
    expect(watching.state.value.own!.channelId, 'here');
    share.stop();
    expect(watching.state.value.own, isNull);
  });

  testWatching('ends everything when the person signs out', (tester) async {
    await open(tester);
    watching.use(null);
    expect(server.sent.last, 'watch_leave');
    expect(alone['here']!.isClosed, isTrue);
    expect(watching.state.value.watched, isEmpty);
    welcome();
    expect(watching.state.value.watched, isEmpty);
  });
}
