/// What `cameras_load.dart` and `shares_load.dart` have in common.
library;

import 'dart:io';

import 'package:livekit_client/livekit_client.dart';

import 'watch_person.dart';

/// The two programs tell each other through this folder what they are ready for.
final _folder = Platform.environment['NULL9_LOAD_FOLDER']!;
const _measured = Duration(seconds: 15);

File file(String name) => File('$_folder/$name');

Future<void> wait(String name) async {
  while (!file(name).existsSync()) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// The processor time that this program has used, in seconds.
double _used() {
  final fields = File('/proc/self/stat')
      .readAsStringSync()
      .split(') ')
      .last
      .split(' ');
  return (int.parse(fields[11]) + int.parse(fields[12])) / 100;
}

int _memory() => ProcessInfo.currentRss ~/ (1024 * 1024);

typedef _Counts = ({
  double used,
  num decoding,
  num pictures,
  num missing,
  num sound,
  num waited,
  num played,
  num bytes,
});

Future<_Counts> _count(WatchPerson who) async {
  num sum(List<Map<dynamic, dynamic>> all, String name) =>
      all.fold(0, (sum, one) => sum + (one[name] as num? ?? 0));
  final (sounds, pictures) = (
    <Map<dynamic, dynamic>>[],
    <Map<dynamic, dynamic>>[],
  );
  for (final person in who.service.room!.remoteParticipants.values) {
    for (final one in person.trackPublications.values) {
      final reports = await one.track?.receiver?.getStats() ?? const [];
      for (final report in reports) {
        if (report.type != 'inbound-rtp') continue;
        (one.kind == TrackType.VIDEO ? pictures : sounds).add(report.values);
      }
    }
  }
  return (
    used: _used(),
    decoding: sum(pictures, 'totalDecodeTime'),
    pictures: sum(pictures, 'framesDecoded'),
    missing:
        sum(sounds, 'concealedSamples') - sum(sounds, 'silentConcealedSamples'),
    sound: sum(sounds, 'totalSamplesReceived'),
    waited: sum(sounds, 'jitterBufferDelay'),
    played: sum(sounds, 'jitterBufferEmittedCount'),
    bytes: sum(pictures, 'bytesReceived'),
  );
}

Future<void> measure(WatchPerson who, String what) async {
  await Future<void>.delayed(const Duration(seconds: 8));
  final (before, clock) = (await _count(who), Stopwatch()..start());
  await Future<void>.delayed(_measured);
  final after = await _count(who);
  final seconds = clock.elapsedMilliseconds / 1000;
  String share(num part) => '${(part / seconds * 100).toStringAsFixed(0)} %';
  stdout.writeln(
    [
      what,
      'one core ${share(after.used - before.used)}',
      'decoding ${share(after.decoding - before.decoding)}',
      '${((after.pictures - before.pictures) / seconds).round()} pictures a second',
      '${((after.bytes - before.bytes) * 8 / seconds / 1000).round()} kbps',
      '${_memory()} MB',
      'sound missing ${((after.missing - before.missing) / (after.sound - before.sound) * 100).toStringAsFixed(2)} %',
      'sound waits ${((after.waited - before.waited) / (after.played - before.played) * 1000).round()} ms',
    ].join(', '),
  );
}
