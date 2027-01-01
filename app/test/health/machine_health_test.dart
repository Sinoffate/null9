import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/health/health_text.dart';
import 'package:null9/health/machine_health.dart';

import 'health_samples.dart';

/// A row for every 10 minutes of [days], with [free] bytes for files after each part of them.
List<HealthRow> _during(double days, double Function(double day) free) => [
  for (var i = 0; i <= days * 144; i++)
    HealthRow(
      at: DateTime.utc(2026, 12, 23).add(Duration(minutes: 10 * i)),
      filesFree: free(i / 144).round(),
    ),
];

void main() {
  test('reads what the server says', () {
    final health = MachineHealth.fromJson(healthJson());
    expect(health.at, DateTime.utc(2026, 12, 30, 12));
    expect(health.files!.free, 14 * gb);
    expect(health.files!.total, 100 * gb);
    expect(health.files!.state, HealthState.watch);
    expect(health.isSameDisk, isFalse);
    expect(health.processor!.used, 12.4);
    expect(health.network!.sent, 750000);
    expect(health.network!.most, 5000000);
    expect((health.people, health.streams), (7, 2));
    expect(health.backups!.last, DateTime.utc(2026, 12, 30, 2));
    expect(health.backups!.copy!.last, DateTime.utc(2026, 12, 30, 2, 1));
    expect(health.warnings.single.about, HealthPart.files);
    expect(health.warnings.single.level, HealthState.watch);
  });

  test('reads what a server can not tell, or this app does not know', () {
    final health = MachineHealth.fromJson({
      ...healthJson(),
      'files': null,
      'processor': null,
      'network': null,
      'memory': {'used': 1, 'free': 1, 'state': 'glowing'},
      'warnings': [
        {'about': 'fans', 'id': 'w', 'level': 'act'},
      ],
    });
    expect(
      (health.files, health.processor, health.network),
      (null, null, null),
    );
    expect(health.memory!.state, HealthState.fine);
    expect(health.warnings, isEmpty);
    final row = HealthRow.fromJson(const {
      'at': '2026-12-30T12:00:00Z',
      'files_free': null,
      'people': 3,
    });
    expect((row.filesFree, row.sent, row.people), (null, null, 3));
  });

  test('reads each kind of warning about backups', () {
    final warnings = HealthWarning.readAll([
      warningJson(about: 'backup'),
      warningJson(about: 'backup_test', level: 'act'),
      warningJson(about: 'backup_copy'),
    ]);
    expect(warnings.map((warning) => warning.about), [
      HealthPart.backup,
      HealthPart.backupTest,
      HealthPart.backupCopy,
    ]);
    expect(noticeOf(warnings[1]).title, 'A backup did not pass its test');
    // Notifications never show the server's words, or these would be new for each reason.
    final titles = {
      for (final about in HealthPart.values)
        for (final level in [HealthState.watch, HealthState.act])
          noticeOf(HealthWarning(about: about, id: 'w', level: level)).title,
    };
    expect(titles, hasLength(greaterThan(9)));
  });

  test(
    'explains what is wrong with a backup, also in words of a newer server',
    () {
      String advice(String about, Json changes) {
        final health = MachineHealth.fromJson({
          ...healthJson(),
          'backups': backupsJson(changes),
          'warnings': [warningJson(about: about)],
        });
        return adviceOn(health.warnings.single, health).text;
      }

      expect(
        advice('backup', {'problem': 'space'}),
        'There is not enough space on the disk. The server tries again every '
        'hour.',
      );
      expect(advice('backup', {}), contains('status'));
      expect(
        advice('backup_test', {'test_problem': 'restore'}),
        startsWith('It could not be restored.'),
      );
      expect(
        advice('backup_copy', {
          'copy': {'last': null, 'problem': 'missing'},
        }),
        startsWith('Its disk is not there.'),
      );
      expect(
        advice('backup', {'problem': 'moonlight'}),
        isNot(contains('moonlight')),
      );
    },
  );

  test('says how long a disk lasts at this pace', () {
    int? files(HealthRow row) => row.filesFree;
    // 10 GB less in 5 days, and 40 GB left.
    final shrinks = _during(5, (day) => (50 - 2 * day) * gb);
    expect(tilFull(shrinks, files)!.inHours / 24, closeTo(20, 0.2));
    // Too short to tell, growing, and hardly shrinking.
    expect(tilFull(_during(2.5, (day) => (50 - day) * gb), files), isNull);
    expect(tilFull(_during(5, (day) => (50 + day) * gb), files), isNull);
    expect(tilFull(_during(5, (_) => 50.0 * gb), files), isNull);
    expect(tilFull(_during(5, (day) => (50 - day / 50) * gb), files), isNull);
    expect(tilFull(const [], files), isNull);
  });

  test('says a time as people do', () {
    String text(num days) => spanText(Duration(hours: (days * 24).round()));
    expect(text(0.4), 'less than a day');
    expect(text(1.2), 'about a day');
    expect(text(9), 'about 9 days');
    expect(text(35), 'about 5 weeks');
    expect(text(120), 'about 4 months');
  });

  test('counts memory as computers are sold with it, and disks as well', () {
    expect(diskText(14 * gb), '14 GB');
    expect(diskText(1000 * gb), '1 TB');
    expect(memoryText(16 << 30), '16 GB');
    expect(memoryText((9.4 * (1 << 30)).round()), '9.4 GB');
    expect(memoryText(600 << 20), '600 MB');
    expect(rateText(750000), '6 Mbit/s');
    expect(rateText(50000), '0.4 Mbit/s');
  });
}
