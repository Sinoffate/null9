import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/debug_log/debug_log.dart';
import 'package:null9/debug_log/log_entry.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/updates/release.dart';

import '../fake_settings_store.dart';

const secret = 'hunter2-voice.example.org';

class Numbered extends LogEntry {
  const Numbered(this.number);
  final int number;
  @override
  String get kind => 'numbered';
  @override
  Map<String, Object?> get values => {'number': number};
}

class Careless extends LogEntry {
  @override
  String get kind => 'careless';
  @override
  Map<String, Object?> get values => {'text': secret};
}

/// An error that names something private.
class Leak implements Exception {
  @override
  String toString() => secret;
}

void main() {
  late Directory folder;
  late Settings settings;
  var now = DateTime.utc(2027, 1, 10, 12);

  DebugLog make({
    int mostBytes = 512 * 1024,
    Directory? at,
    Duration cleansEvery = const Duration(hours: 1),
  }) {
    // A log goes on cleaning after its test, and must not do that in the next one's folder.
    final own = at ?? folder;
    return DebugLog(
      cleansEvery: cleansEvery,
      folder: () async => Directory('${own.path}/log'),
      now: () => now,
      mostBytes: mostBytes,
    );
  }

  setUp(() async {
    now = DateTime.utc(2027, 1, 10, 12);
    folder = await Directory.systemTemp.createTemp('null9-log');
    settings = Settings(FakeSettingsStore());
  });
  tearDown(() => folder.delete(recursive: true));

  test('keeps entries for the next run of the app', () async {
    final first = make();
    await first.follow(settings);
    first.add(const Numbered(1));
    await first.flush();
    final second = make();
    await second.follow(settings);
    second.add(const Numbered(2));
    expect(
      await second.read(),
      '2027-01-10T12:00:00.000Z numbered number=1\n'
      '2027-01-10T12:00:00.000Z numbered number=2\n',
    );
  });

  test('refuses text that is not known to be safe', () {
    expect(() => Careless().write(now), throwsArgumentError);
  });

  test('says where an error comes from and not what it says', () async {
    final log = make();
    await log.follow(settings);
    final trace = StackTrace.fromString(
      '#0      Session.open.<anonymous closure> (package:null9/state/session.dart:12:3)\n'
      '#1      _rootRun (dart:async/zone.dart:1399:13)\n'
      '<asynchronous suspension>\n'
      '#2      main (file:///home/$secret/main.dart:1:1)\n'
      '$secret\n'
      '#3      read (package:null9/a.dart:1:1) $secret\n',
    );
    log.addFault(Leak(), trace);
    final text = await log.read();
    expect(text, contains('fault type=Leak\n'));
    expect(
      text,
      contains(
        '    Session.open.<anonymous closure> (package:null9/state/session.dart:12:3)\n'
        '    _rootRun (dart:async/zone.dart:1399:13)\n',
      ),
    );
    expect(text, isNot(contains(secret)));
    expect(text.split('\n'), hasLength(4));
  });

  test('a real trace keeps its places', () {
    final lines = SafeText.trace(StackTrace.current);
    expect(lines.join(), contains('package:'));
  });

  test('takes only numbers from the version of the system', () {
    String shown(String text) => '${SafeText.systemVersion(text)}';
    expect(shown('Linux 6.8.0-45-generic #46-Ubuntu $secret'), '6.8.0');
    expect(shown('"Windows 11 Pro" 10.0 (Build 26100)'), '10.0 26100');
    expect(shown(secret), isEmpty);
  });

  test('an error that comes back all the time does not fill the log', () async {
    final log = make();
    await log.follow(settings);
    for (var n = 0; n < 250; n++) {
      log.addFault(Leak(), null);
    }
    log.addFault(const FormatException(secret), null);
    expect(
      [
        for (final line in (await log.read()).trim().split('\n'))
          line.substring(25),
      ],
      [
        'fault type=Leak',
        'fault type=Leak times=10',
        'fault type=Leak times=100',
        'fault type=FormatException',
      ],
    );
  });

  test('never holds more than two files', () async {
    final log = make(mostBytes: 1000);
    await log.follow(settings);
    for (var n = 0; n < 200; n++) {
      log.add(Numbered(n));
      await log.flush();
    }
    final text = await log.read();
    expect(text.length, inInclusiveRange(1000, 2000));
    expect(text, endsWith('number=199\n'));
  });

  test('drops what is older than a week when the app starts', () async {
    final first = make();
    await first.follow(settings);
    first.add(const Numbered(1));
    first.addFault(Leak(), StackTrace.current);
    await first.flush();
    now = now.add(const Duration(days: 4));
    first.add(const Numbered(2));
    await first.flush();

    now = now.add(const Duration(days: 4));
    final second = make();
    await second.follow(settings);
    expect(await second.read(), '2027-01-14T12:00:00.000Z numbered number=2\n');
  });

  test('drops what is older than a week while the app stays open', () async {
    final log = make(cleansEvery: const Duration(milliseconds: 5));
    await log.follow(settings);
    log.add(const Numbered(1));
    await log.flush();
    final file = File('${folder.path}/log/newer.txt');
    expect(await file.exists(), isTrue);

    // Nothing is written or read here, so only its own clock can do it.
    now = now.add(const Duration(days: 8));
    for (var n = 0; n < 200 && await file.exists(); n++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(await file.exists(), isFalse);
  });

  test('never shows what is older than a week', () async {
    final log = make();
    await log.follow(settings);
    log.add(const Numbered(1));
    await log.flush();
    now = now.add(const Duration(days: 8));
    log.add(const Numbered(2));
    expect(await log.read(), '2027-01-18T12:00:00.000Z numbered number=2\n');
  });

  test('turning it off deletes it, and nothing is added', () async {
    final log = make();
    await log.follow(settings);
    log.add(const Numbered(1));
    await log.flush();
    DebugLog.setOnIn(settings, false);
    log.add(const Numbered(2));
    expect(await log.read(), isEmpty);
    expect(await Directory('${folder.path}/log').list().toList(), isEmpty);

    DebugLog.setOnIn(settings, true);
    log.add(const Numbered(3));
    expect(await log.read(), contains('number=3'));
  });

  test('a disk that fails breaks nothing', () async {
    final file = File('${folder.path}/file');
    await file.writeAsString('');
    final log = make(at: Directory(file.path));
    await log.follow(settings);
    log.add(const Numbered(1));
    expect(await log.read(), isEmpty);
  });

  test(
    'writes down errors that nothing caught, and still shows them',
    () async {
      final log = make();
      await log.follow(settings);
      TestWidgetsFlutterBinding.ensureInitialized();
      final before = FlutterError.onError;
      final system = PlatformDispatcher.instance;
      final beforeSystem = system.onError;
      addTearDown(() {
        FlutterError.onError = before;
        system.onError = beforeSystem;
      });
      var shown = 0;
      FlutterError.onError = (_) => shown++;
      system.onError = null;
      logFaultsTo(log);
      FlutterError.onError!(FlutterErrorDetails(exception: Leak()));
      // Still not handled, so the system hears of it as before.
      expect(
        system.onError!(const FormatException(), StackTrace.empty),
        isFalse,
      );
      expect(shown, 1);
      final text = await log.read();
      expect(text, contains('type=Leak'));
      expect(text, contains('type=FormatException'));
    },
  );

  test('says which version runs', () {
    const entry = AppStarted(
      version: AppVersion(0, 4, 0, 63),
      system: LogSystem.linux,
      systemVersion: 'Linux 6.8.0',
    );
    expect(
      entry.write(now),
      '2027-01-10T12:00:00.000Z app started version=0.4.0-test.63 '
      'system=linux system_version=6.8.0\n',
    );
  });
}
