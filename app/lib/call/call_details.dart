import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;

/// How the voice of a call does on its way between this device and the media server. All of
/// it comes from this device, and holds no addresses. The ping and the lost parts also go to
/// the owner and administrators of the server: see `ConnectionNews`.
@immutable
class CallDetails {
  const CallDetails({
    this.ping,
    this.received = const VoiceWay(),
    this.sent = const VoiceWay(),
    this.held,
    this.codec,
  });

  /// To the media server and back.
  final Duration? ping;

  /// The voices of the others.
  final VoiceWay received;

  /// This person's own voice, as the media server gets it.
  final VoiceWay sent;

  /// How long sound waits on this device, so that it plays evenly.
  final Duration? held;

  /// Such as `opus`.
  final String? codec;

  /// The first thing to look at if voices do not sound well.
  CallProblem? get problem {
    if ((sent.lost ?? 0) >= 0.02) return CallProblem.lossSent;
    if ((received.lost ?? 0) >= 0.02) return CallProblem.lossReceived;
    if ((ping ?? Duration.zero) >= const Duration(milliseconds: 250)) {
      return CallProblem.ping;
    }
    const uneven = Duration(milliseconds: 40);
    if ((received.jitter ?? Duration.zero) >= uneven ||
        (sent.jitter ?? Duration.zero) >= uneven) {
      return CallProblem.jitter;
    }
    return null;
  }
}

/// Voice in one direction. The numbers are null while too little sound goes that way.
@immutable
class VoiceWay {
  const VoiceWay({this.kbps, this.lost, this.jitter});

  final int? kbps;

  /// The part that got lost on the way lately, from 0 to 1. It includes what was sent again
  /// in time, because voices come later when that happens. When many packets in a row get
  /// lost on the way to this device, it is more than this says.
  final double? lost;

  /// How unevenly packets arrive.
  final Duration? jitter;
}

enum CallProblem { lossSent, lossReceived, ping, jitter }

/// Works out [CallDetails] from what the media library counts.
class CallMeter {
  /// How far back the numbers look. A shorter time makes one lost packet look like much.
  static const _window = Duration(seconds: 10);

  /// A second of voice. Fewer packets say little about how many get lost.
  static const _enough = 50;

  var _last = <String, _Counts>{};
  Duration? _lastAt;
  final _steps = Queue<_Step>();

  /// Takes the newest reports about all connections of the call. The tracks in [notVoice],
  /// such as the sound of a shared screen, do not count.
  CallDetails read(
    List<StatsReport> reports,
    Duration now, {
    Set<String> notVoice = const {},
  }) {
    final byId = {for (final report in reports) report.id: report.values};
    final counts = <String, _Counts>{};
    final received = _Sum(), sent = _Sum();
    num heldFor = 0, held = 0;
    String? codec;
    for (final StatsReport(:id, :type, :values) in reports) {
      final isMine = type == 'outbound-rtp';
      if (values['kind'] != 'audio' || !isMine && type != 'inbound-rtp') {
        continue;
      }
      // What we send names its track only in the report about where it comes from.
      final source = isMine ? byId[values['mediaSourceId']] : values;
      if (notVoice.contains(source?['trackIdentifier'])) continue;
      num count(String name) => values[name] as num? ?? 0;
      // What the media server says about the voice we send.
      final answer = isMine
          ? byId[values['remoteId']] ??
                reports
                    .where(
                      (one) =>
                          one.type == 'remote-inbound-rtp' &&
                          one.values['ssrc'] == values['ssrc'],
                    )
                    .firstOrNull
                    ?.values
          : values;
      final now = counts[id] = _Counts(
        packets: isMine
            ? count('packetsSent') - count('retransmittedPacketsSent')
            : count('packetsReceived'),
        missing: answer?['packetsLost'] as num? ?? 0,
        // The library does not count what arrives after we asked for it again, only how
        // often we asked.
        again: count(isMine ? 'retransmittedPacketsSent' : 'nackCount'),
        bytes: isMine
            ? count('bytesSent') + count('headerBytesSent')
            : count('bytesReceived') + count('headerBytesReceived'),
        heldFor: count('jitterBufferDelay'),
        held: count('jitterBufferEmittedCount'),
      );
      final before = _last[id];
      // New, or sent again from the start.
      if (before == null || now.packets < before.packets) continue;
      final packets = now.packets - before.packets;
      final way = isMine ? sent : received;
      way
        ..packets += packets
        ..missing += now.missing - before.missing
        ..again += now.again - before.again
        ..bytes += now.bytes - before.bytes
        ..isLossKnown |= answer != null;
      if (packets == 0) continue;
      heldFor += now.heldFor - before.heldFor;
      held += now.held - before.held;
      if (answer?['jitter'] case final num jitter) {
        way.jitter = max(way.jitter ?? 0, jitter);
      }
      codec ??= (byId[values['codecId']]?['mimeType'] as String?)
          ?.split('/')
          .last;
    }
    if (_lastAt case final lastAt?) {
      _steps.add(
        _Step(
          from: lastAt,
          to: now,
          received: received,
          sent: sent,
          heldFor: heldFor,
          held: held,
          codec: codec,
        ),
      );
    }
    _last = counts;
    _lastAt = now;
    while (_steps.length > 1 && now - _steps.first.from > _window) {
      _steps.removeFirst();
    }

    final allHeld = _steps.fold<num>(0, (sum, step) => sum + step.held);
    return CallDetails(
      ping: _pingOf(reports),
      received: _wayOf((step) => step.received, isMine: false),
      sent: _wayOf((step) => step.sent, isMine: true),
      held: allHeld > 0
          ? _seconds(
              _steps.fold<num>(0, (sum, step) => sum + step.heldFor) / allHeld,
            )
          : null,
      codec: _steps.map((step) => step.codec).nonNulls.lastOrNull,
    );
  }

  VoiceWay _wayOf(_Sum Function(_Step) of, {required bool isMine}) {
    if (_steps.isEmpty) return const VoiceWay();
    num packets = 0, missing = 0, again = 0, bytes = 0;
    num? jitter;
    var isLossKnown = false;
    for (final sum in _steps.map(of)) {
      packets += sum.packets;
      missing += sum.missing;
      again += sum.again;
      bytes += sum.bytes;
      jitter = sum.jitter ?? jitter;
      isLossKnown |= sum.isLossKnown;
    }
    if (packets < _enough) return const VoiceWay();
    // It can go down, when something comes later than others.
    missing = max(0, missing);
    // What we asked for again may still be missing. The server asks for all that it
    // misses too, so what we sent again is most of what got lost.
    final lost = max(missing, again);
    final time = _steps.last.to - _steps.first.from;
    return VoiceWay(
      kbps: (bytes * 8 / (time.inMicroseconds / 1000)).round(),
      // Everything that was sent, or what arrived and what did not.
      lost: isLossKnown
          ? min(1, lost / (isMine ? packets : packets + missing))
          : null,
      jitter: jitter == null ? null : _seconds(jitter),
    );
  }

  /// The slower one of the connections for sending and receiving. Other ways to the server
  /// may have been tried before, and don't count.
  static Duration? _pingOf(List<StatsReport> reports) {
    final chosen = {
      for (final report in reports)
        if (report.type == 'transport')
          report.values['selectedCandidatePairId'],
    };
    num? slowest;
    for (final StatsReport(:id, :type, :values) in reports) {
      if (type != 'candidate-pair' || !chosen.contains(id)) continue;
      if (values['currentRoundTripTime'] case final num time) {
        slowest = max(slowest ?? 0, time);
      }
    }
    return slowest == null ? null : _seconds(slowest);
  }

  static Duration _seconds(num seconds) =>
      Duration(microseconds: (seconds * 1000000).round());
}

/// What the library has counted about one track so far.
class _Counts {
  const _Counts({
    required this.packets,
    required this.missing,
    required this.again,
    required this.bytes,
    required this.heldFor,
    required this.held,
  });

  final num packets;
  final num missing;
  final num again;
  final num bytes;
  final num heldFor;
  final num held;
}

/// All tracks in one direction, between two looks.
class _Sum {
  num packets = 0;
  num missing = 0;
  num again = 0;
  num bytes = 0;
  num? jitter;

  /// The server takes a moment to say how much of our voice it got.
  bool isLossKnown = false;
}

class _Step {
  const _Step({
    required this.from,
    required this.to,
    required this.received,
    required this.sent,
    required this.heldFor,
    required this.held,
    required this.codec,
  });

  final Duration from;
  final Duration to;
  final _Sum received;
  final _Sum sent;
  final num heldFor;
  final num held;
  final String? codec;
}
