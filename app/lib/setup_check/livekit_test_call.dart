// The kit has no public way to make its connections in another way.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:flutter_webrtc/src/native/rtc_peerconnection_impl.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/core/engine.dart';

import '../call/call_access.dart';
import '../call/call_room.dart';
import '../call/check_room.dart';
import '../call/constant_bitrate.dart';
import 'findings.dart';
import 'test_call.dart';

/// Joins the room twice and sends a few random bytes from one end to the other, through the
/// media server. Neither end may send sound or a picture, and no microphone is opened.
class LiveKitTestCall implements TestCall {
  const LiveKitTestCall();

  /// A way that is open takes far less than this, also from another continent.
  static const _patience = Duration(seconds: 8);
  static const _every = Duration(milliseconds: 200);

  /// As many as in a fifth of a second of talking. One could be chance.
  static const _enough = 10;

  @override
  Future<CallResult> run(
    CheckPlace place,
    CallWay way, {
    required Future<void> stopped,
  }) async {
    final result = Completer<CallResult>();
    void finish(CallResult found) {
      if (!result.isCompleted) result.complete(found);
    }

    final ends = [_End(place.hearToken, way), _End(place.sendToken, way)];
    final [hearer, sender] = ends;
    for (final (end, other) in [(hearer, sender), (sender, hearer)]) {
      void look(RoomEvent _) {
        if (!end.seesOnly(other)) finish(CallResult.notPrivate);
      }

      end.events
        ..on<RoomConnectedEvent>(look)
        ..on<ParticipantConnectedEvent>(look);
    }
    final random = Random.secure();
    final sent = List.generate(40, (_) => random.nextInt(256));
    var arrived = 0;
    final hasArrived = Completer<void>();
    hearer.events.on<DataReceivedEvent>((event) {
      if (listEquals(event.data, sent) && ++arrived == _enough) {
        hasArrived.complete();
      }
    });
    // Joining fails in the same way whether the server or the port is at fault.
    void giveUp() => finish(
      ends.every((end) => end.hasJoined)
          ? CallResult.blocked
          : CallResult.notStarted,
    );
    final timer = Timer(_patience, giveUp);
    unawaited(stopped.then((_) => finish(CallResult.notStarted)));
    Timer? sending;

    Future<void> call() async {
      final server = CallAccess.addressOf(place.server);
      await Future.wait([for (final end in ends) end.join(server)]);
      if (result.isCompleted) return;
      Future<void> send() async {
        for (var i = 0; i < _enough && !result.isCompleted; i++) {
          await sender.room.localParticipant!.publishData(sent);
        }
      }

      await send();
      // Such packets are not sent again when one gets lost.
      sending = Timer.periodic(_every, (_) => send().ignore());
      await hasArrived.future;
      final ways = [for (final end in ends) ...await end.waysInUse()];
      finish(
        ways.isNotEmpty && ways.every((used) => used == way.name)
            ? CallResult.through
            : CallResult.blocked,
      );
    }

    unawaited(
      // What the kit says can hold the address or a token.
      call().catchError((_) => giveUp()),
    );
    try {
      return await result.future;
    } finally {
      timer.cancel();
      sending?.cancel();
      await Future.wait([for (final end in ends) end.close()]);
    }
  }
}

class _End {
  _End(this._token, CallWay way) {
    final options = const RoomOptions();
    room = Room(
      roomOptions: options,
      engine: Engine(
        connectOptions: _connection,
        roomOptions: options,
        signalClient: ConstantBitrateSignals(),
        peerConnectionCreate: (configuration, [_ = const {}]) async {
          hasJoined = true;
          final made = await rtc.WebRTC.invokeMethod('createPeerConnection', {
            'configuration': {
              ...configuration,
              // The server has an address of its own, so it needs none of this. Asking would
              // mix in another port.
              'iceServers': <Map<String, dynamic>>[],
              'iceTransportPolicy': 'all',
            },
            'constraints': {
              'mandatory': <String, dynamic>{},
              'optional': [
                {'DtlsSrtpKeyAgreement': true},
              ],
            },
          });
          return _OneWay(
            made['peerConnectionId'] as String,
            configuration,
            way,
          );
        },
      ),
    );
    events = room.createListener();
  }

  static const _connection = ConnectOptions(
    autoSubscribe: false,
    singlePeerConnection: false,
  );

  final String _token;
  late final Room room;
  late final EventsListener<RoomEvent> events;
  late final _identity = CallAccess.identityIn(_token);

  /// Whether the media server let it in, which goes over the same port as messages.
  bool hasJoined = false;

  Future<void> join(String server) =>
      room.connect(server, _token, connectOptions: _connection);

  bool seesOnly(_End other) => room.remoteParticipants.values.every(
    (person) => person.identity == other._identity,
  );

  /// Such as `udp`, for each connection that is open.
  Future<List<String?>> waysInUse() async {
    final reports = await reportsOf(room);
    final chosen = {
      for (final report in reports)
        if (report.type == 'transport')
          report.values['selectedCandidatePairId'],
    };
    final names = {
      for (final report in reports)
        if (chosen.contains(report.id)) report.values['remoteCandidateId'],
    };
    return [
      for (final report in reports)
        if (names.contains(report.id))
          (report.values['protocol'] as String?)?.toLowerCase(),
    ];
  }

  Future<void> close() async {
    for (final step in [events.dispose, room.disconnect, room.dispose]) {
      try {
        await step().timeout(const Duration(seconds: 2));
      } catch (_) {
        // The server closes the room too.
      }
    }
  }
}

/// A connection that only learns of addresses for one way, and only tells of its own for it.
class _OneWay extends RTCPeerConnectionNative {
  _OneWay(super._peerConnectionId, super._configuration, this._way);

  final CallWay _way;

  @override
  Future<void> addCandidate(rtc.RTCIceCandidate candidate) async {
    if (isOfWay(candidate.candidate ?? '', _way)) {
      await super.addCandidate(candidate);
    }
  }

  @override
  Future<void> setRemoteDescription(rtc.RTCSessionDescription description) =>
      super.setRemoteDescription(_only(description));

  @override
  Future<rtc.RTCSessionDescription> createOffer([
    Map<String, dynamic>? constraints,
  ]) async => _only(await super.createOffer(constraints ?? {}));

  @override
  Future<rtc.RTCSessionDescription> createAnswer([
    Map<String, dynamic>? constraints,
  ]) async => _only(await super.createAnswer(constraints ?? {}));

  @override
  set onIceCandidate(void Function(rtc.RTCIceCandidate candidate)? listener) {
    super.onIceCandidate = listener == null
        ? null
        : (candidate) {
            if (isOfWay(candidate.candidate ?? '', _way)) listener(candidate);
          };
  }

  rtc.RTCSessionDescription _only(rtc.RTCSessionDescription description) =>
      rtc.RTCSessionDescription(
        onlyWay(description.sdp ?? '', _way),
        description.type,
      );
}

/// Whether [candidate], an address as WebRTC writes it, is for this way. The end of a list of
/// them is for both.
bool isOfWay(String candidate, CallWay way) {
  final words = candidate.split(' ');
  return words.length < 3 || words[2].toLowerCase() == way.name;
}

/// Takes the addresses for the other way out of [sdp], which describes a connection.
String onlyWay(String sdp, CallWay way) => [
  for (final line in sdp.split('\n'))
    if (!line.startsWith('a=candidate:') || isOfWay(line, way)) line,
].join('\n');
