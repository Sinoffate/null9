import 'package:flutter_test/flutter_test.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/updates/update_checks.dart';

import '../fake_releases.dart';
import '../fake_settings_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Settings settings;
  late FakeReleases releases;
  late DateTime now;
  late UpdateChecks checks;

  setUp(() {
    settings = Settings(FakeSettingsStore());
    releases = FakeReleases()..versions = ['9999.0.0', '0.0.1'];
    now = DateTime.utc(2027, 1, 31, 12);
    checks = UpdateChecks(settings, source: releases, now: () => now);
  });

  test('sends nothing before an answer', () async {
    await checks.start();
    expect(checks.isOn, isNull);
    expect(releases.checks, 0);
  });

  test('sends nothing after a no', () async {
    await checks.answer(false);
    await checks.start();
    expect(checks.isOn, isFalse);
    expect(releases.checks, 0);
  });

  test('looks at once after a yes, then at most once a day', () async {
    await checks.answer(true);
    expect(releases.checks, 1);
    expect(checks.found.single.version.toString(), '9999.0.0');
    expect(checks.hasNews, isTrue);
    now = now.add(const Duration(hours: 23, minutes: 59));
    await checks.start();
    expect(releases.checks, 1);
    now = now.add(const Duration(minutes: 1));
    await checks.start();
    expect(releases.checks, 2);
  });

  test('says nothing about a failed check, and waits a day', () async {
    releases.fails = true;
    await checks.answer(true);
    await checks.start();
    expect(checks.hasNews, isFalse);
    expect(releases.checks, 1);
  });

  test('looks again when the clock was ahead', () async {
    await checks.answer(true);
    now = now.subtract(const Duration(days: 30));
    await checks.start();
    expect(releases.checks, 2);
  });

  test('says nothing when no newer version is out', () async {
    releases.versions = ['0.0.1'];
    await checks.answer(true);
    expect(checks.hasNews, isFalse);
    releases.versions = [];
    now = now.add(const Duration(days: 1));
    await checks.start();
    expect(checks.hasNews, isFalse);
  });
}
