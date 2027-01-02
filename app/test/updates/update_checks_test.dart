import 'package:flutter_test/flutter_test.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/updates/release.dart';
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

  test('looks for test versions once an hour, for who wants them', () async {
    await checks.answer(true);
    expect(releases.withTests, isFalse);
    checks.chooseTests(true);
    expect((checks.found.length, checks.hasNews), (0, false));
    now = now.add(const Duration(minutes: 59));
    await checks.start();
    expect(releases.checks, 1);
    now = now.add(const Duration(minutes: 1));
    await checks.start();
    expect((releases.checks, releases.withTests), (2, true));
  });

  test('offers test versions unasked only to test versions', () {
    expect(checks.getsTests(const AppVersion(0, 3, 0)), isFalse);
    expect(checks.getsTests(const AppVersion(0, 3, 0, 1)), isTrue);
    checks.chooseTests(false);
    expect(checks.getsTests(const AppVersion(0, 3, 0, 1)), isFalse);
  });

  test('goes back no further than the last release it came with', () {
    AppVersion? oldest(String changelog) =>
        oldestToGoBackTo(parseChangelog(changelog));
    const old =
        '## 0.3.0 - 2027-01-31\n\n- A.\n\n## 0.2.0 - 2027-01-01\n\n- B.\n';
    expect(
      oldest('## 0.3.1-test.4 - 2027-02-01\n\n- C.\n\n$old'),
      const AppVersion(0, 3, 0),
    );
    expect(
      oldest(
        '## 0.4.0-test.4 - 2027-02-01\n\n- C.\n\n'
        '## 0.4.0 - Not released yet\n\n- D.\n\n$old',
      ),
      const AppVersion(0, 3, 0),
    );
    expect(oldest(old), isNull);
    expect(oldest('## 0.3.0-test.1 - 2027-01-02\n\n- C.\n'), isNull);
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

  test('looks for nothing at start where something else updates it', () async {
    checks.chooseTests(true);
    final managed = UpdateChecks(
      settings,
      source: releases,
      now: () => now,
      packageManager: 'winget',
    );
    await managed.answer(true);
    expect(releases.checks, 0);
    // A choice from before counts for nothing, because winget has no test versions.
    expect(managed.getsTests(const AppVersion(0, 3, 0)), isFalse);
    expect(managed.getsTests(const AppVersion(0, 3, 0, 5)), isTrue);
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
