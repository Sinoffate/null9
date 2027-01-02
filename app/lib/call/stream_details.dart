import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;

/// How a stream does on its way between this device and the media server. All of it comes
/// from this device, so nobody else hears of it. It holds no addresses.
@immutable
class StreamDetails {
  const StreamDetails({
    required this.isMine,
    this.width,
    this.height,
    this.frameRate,
    this.kbps,
    this.goalKbps,
    this.codec,
    this.usesHardware,
    this.roundTrip,
    this.held,
    this.lost,
    this.skipped,
    this.limit,
  });

  /// Whether this device sends it. Otherwise it receives it.
  final bool isMine;

  final int? width;
  final int? height;

  /// Pictures per second. A screen on which little moves has fewer.
  final double? frameRate;
  final int? kbps;

  /// The most that a graphics card may send now. It is the limit for the picture, or less if
  /// the connection seems to carry less. Null for anything else.
  final int? goalKbps;

  /// Such as `VP8`.
  final String? codec;

  /// Whether the graphics hardware of this device does its part of the work, and not the
  /// processor. That is to encode what it sends, and to decode what it receives.
  final bool? usesHardware;

  /// To the media server and back.
  final Duration? roundTrip;

  /// How long pictures wait on this device, so that they play evenly.
  final Duration? held;

  /// The part that got lost lately, from 0 to 1.
  final double? lost;

  /// The part of the pictures that came too late to show lately, from 0 to 1.
  final double? skipped;

  /// What keeps this device from sending a better picture now.
  final SendLimit? limit;

  /// What the person who shares encodes with, as far as the codec tells. Null9 encodes VP8
  /// on the processor, and H.264 only comes from a graphics card or from OBS.
  StreamEncoder? get theirEncoder => switch (codec?.toUpperCase()) {
    _ when isMine => null,
    'VP8' => StreamEncoder.processor,
    'H264' => StreamEncoder.cardOrObs,
    _ => null,
  };

  /// The first thing to look at if it does not run well.
  StreamTrouble? get trouble {
    if ((lost ?? 0) >= 0.02) return StreamTrouble.loss;
    if (limit == SendLimit.connection) return StreamTrouble.slowConnection;
    if (limit == SendLimit.device || (skipped ?? 0) >= 0.1) {
      return StreamTrouble.slowDevice;
    }
    if ((roundTrip ?? Duration.zero) >= const Duration(milliseconds: 250)) {
      return StreamTrouble.delay;
    }
    return null;
  }
}

enum StreamEncoder { processor, cardOrObs }

enum SendLimit { connection, device }

enum StreamTrouble { loss, slowConnection, slowDevice, delay }

/// Works out [StreamDetails] from what the media library counts.
class StreamMeter {
  StreamMeter({required this.isMine});

  /// How far back the numbers look. Less jumps around, and more hides what is going on.
  static const _window = Duration(seconds: 4);

  /// Our own names for two values that no report of the media library has: how much a graphics
  /// card may send now, as the connection allows, and the most that it could get. Both are in
  /// kilobits per second.
  static const goal = 'goalKbps';
  static const most = 'mostKbps';

  final bool isMine;
  final _samples = Queue<_Sample>();

  /// Takes the newest reports about the track. Null if they say nothing about it.
  StreamDetails? read(List<StatsReport> reports, Duration now) {
    Map<dynamic, dynamic>? find(
      String type, [
      bool Function(StatsReport)? fits,
    ]) => reports
        .where((one) => one.type == type && (fits?.call(one) ?? true))
        .firstOrNull
        ?.values;

    final type = isMine ? 'outbound-rtp' : 'inbound-rtp';
    final report = reports.where((one) => one.type == type).firstOrNull;
    if (report == null) {
      _samples.clear();
      return null;
    }
    final values = report.values;
    num? count(String name) => values[name] as num?;

    final sample = _Sample(
      at: now,
      stream: report.id,
      bytes:
          (count(isMine ? 'bytesSent' : 'bytesReceived') ?? 0) +
          (count(isMine ? 'headerBytesSent' : 'headerBytesReceived') ?? 0),
      frames: count(isMine ? 'framesSent' : 'framesDecoded') ?? 0,
      packets: count('packetsReceived') ?? 0,
      lost: count('packetsLost') ?? 0,
      skipped: count('framesDropped') ?? 0,
      heldFor: count('jitterBufferDelay') ?? 0,
      held: count('jitterBufferEmittedCount') ?? 0,
    );
    // It is sent again from the start.
    if (_samples.lastOrNull case final last?
        when last.stream != sample.stream || last.bytes > sample.bytes) {
      _samples.clear();
    }
    _samples.add(sample);
    while (_samples.length > 2 && now - _samples.first.at > _window) {
      _samples.removeFirst();
    }
    final before = _samples.first;
    final seconds = (now - before.at).inMicroseconds / 1000000;
    double? perSecond(num amount) => seconds > 0 ? amount / seconds : null;

    final frames = sample.frames - before.frames;
    final packets = sample.packets - before.packets;
    // It can go down, when something comes later than others.
    final lost = (sample.lost - before.lost).clamp(0, double.infinity);
    final skipped = sample.skipped - before.skipped;
    final held = sample.held - before.held;
    final answer = find('remote-inbound-rtp');
    final way = _wayOf(reports);
    final trip =
        (way?['currentRoundTripTime'] ?? answer?['roundTripTime']) as num?;
    final bits = perSecond((sample.bytes - before.bytes) * 8);
    return StreamDetails(
      isMine: isMine,
      width: count('frameWidth')?.toInt(),
      height: count('frameHeight')?.toInt(),
      frameRate: perSecond(frames),
      kbps: bits == null ? null : (bits / 1000).round(),
      goalKbps: count(goal)?.toInt(),
      codec:
          (find('codec', (one) => one.id == values['codecId'])?['mimeType']
                  as String?)
              ?.split('/')
              .last,
      usesHardware: _yesOrNo(
        values[isMine ? 'powerEfficientEncoder' : 'powerEfficientDecoder'],
      ),
      roundTrip: trip == null ? null : _seconds(trip),
      held: held > 0
          ? _seconds((sample.heldFor - before.heldFor) / held)
          : null,
      lost: isMine
          ? (answer?['fractionLost'] as num?)?.toDouble()
          : packets + lost > 0
          ? lost / (packets + lost)
          : null,
      skipped: isMine || frames + skipped <= 0
          ? null
          : skipped / (frames + skipped),
      limit: switch (values['qualityLimitationReason']) {
        'bandwidth' when isMine => SendLimit.connection,
        'cpu' when isMine => SendLimit.device,
        // The media library does not notice this for a graphics card.
        _ when _isHeldBack(bits, count(goal), count(most)) =>
          SendLimit.connection,
        _ => null,
      },
    );
  }

  /// Whether a card uses up a [goal] that is far below the [most] it could get. While little
  /// moves it needs less, and then nobody knows how much the connection can carry.
  static bool _isHeldBack(double? bits, num? goal, num? most) =>
      bits != null &&
      goal != null &&
      most != null &&
      goal < most * 0.7 &&
      bits / 1000 > goal * 0.8;

  /// The way to the server that is in use. Others may have been tried before.
  static Map<dynamic, dynamic>? _wayOf(List<StatsReport> reports) {
    final chosen = {
      for (final report in reports)
        if (report.type == 'transport')
          report.values['selectedCandidatePairId'],
    };
    final ways = reports.where((report) => report.type == 'candidate-pair');
    return (ways.where((way) => chosen.contains(way.id)).firstOrNull ??
            ways
                .where((way) => way.values['currentRoundTripTime'] != null)
                .firstOrNull)
        ?.values;
  }

  static Duration _seconds(num seconds) =>
      Duration(microseconds: (seconds * 1000000).round());

  /// Some platforms give these as text.
  static bool? _yesOrNo(Object? value) => switch (value) {
    true || 'true' || 1 => true,
    false || 'false' || 0 => false,
    _ => null,
  };
}

class _Sample {
  const _Sample({
    required this.at,
    required this.stream,
    required this.bytes,
    required this.frames,
    required this.packets,
    required this.lost,
    required this.skipped,
    required this.heldFor,
    required this.held,
  });

  final Duration at;
  final String stream;
  final num bytes;
  final num frames;
  final num packets;
  final num lost;
  final num skipped;
  final num heldFor;
  final num held;
}

/// Measures a stream as often as [every] says, for as long as someone listens. Gives null
/// while there is nothing to measure. [reports] asks for the newest reports, and may throw
/// while the connection is being rebuilt.
Stream<StreamDetails?> measureStream({
  required bool isMine,
  required Future<List<StatsReport>> Function() reports,
  Duration every = const Duration(seconds: 1),
}) {
  final meter = StreamMeter(isMine: isMine);
  final clock = Stopwatch()..start();
  late final StreamController<StreamDetails?> details;
  Timer? timer;
  var isLooking = false;

  Future<void> look() async {
    if (isLooking) return;
    isLooking = true;
    List<StatsReport> newest;
    try {
      newest = await reports();
    } catch (_) {
      newest = const [];
    }
    isLooking = false;
    if (timer != null) details.add(meter.read(newest, clock.elapsed));
  }

  details = StreamController(
    onListen: () {
      timer = Timer.periodic(every, (_) => look());
      unawaited(look());
    },
    onCancel: () {
      timer?.cancel();
      timer = null;
    },
  );
  return details.stream;
}

/// The same for a program of its own, whose [counts] arrive by themselves while it sends. Ends
/// with them.
Stream<StreamDetails?> measureCounts(Stream<List<StatsReport>> counts) {
  final meter = StreamMeter(isMine: true);
  final clock = Stopwatch()..start();
  late final StreamController<StreamDetails?> details;
  StreamSubscription<List<StatsReport>>? arriving;
  Timer? silence;

  // Again and again, because whoever listens counts how long nothing went out.
  void wait() {
    silence?.cancel();
    silence = Timer.periodic(
      const Duration(milliseconds: 2500),
      (_) => details.add(null),
    );
  }

  details = StreamController(
    onListen: () {
      wait();
      arriving = counts.listen(
        (newest) {
          wait();
          details.add(meter.read(newest, clock.elapsed));
        },
        onDone: () {
          silence?.cancel();
          unawaited(details.close());
        },
      );
    },
    onCancel: () {
      silence?.cancel();
      unawaited(arriving?.cancel());
    },
  );
  return details.stream;
}
