import '../api/models.dart';

/// How something on the machine does: fine, worth a look, or in need of help now.
enum HealthState {
  fine,
  watch,
  act;

  static HealthState _read(Object? name) => values.asNameMap()[name] ?? fine;
}

/// What the server warns about.
enum HealthPart {
  files,
  database,
  memory,
  upload,
  backup,
  backupTest('backup_test'),
  backupCopy('backup_copy');

  const HealthPart([this._wire]);

  /// Null where the server uses the same word.
  final String? _wire;

  /// Null for what only a newer app knows.
  static HealthPart? _read(Object? word) =>
      values.where((part) => (part._wire ?? part.name) == word).firstOrNull;
}

/// A disk or the memory, in bytes.
class Space {
  const Space({required this.used, required this.free, required this.state});

  static Space? _read(Object? json) => switch (json) {
    final Json json => Space(
      used: json['used'] as int,
      free: json['free'] as int,
      state: HealthState._read(json['state']),
    ),
    _ => null,
  };

  final int used;
  final int free;
  final HealthState state;

  int get total => used + free;
  double get part => total == 0 ? 1 : used / total;
}

/// In bytes a second. [most] is what the host said that the line can send.
typedef Network = ({int sent, int received, int? most, HealthState state});

/// Something that the host hears of once. It keeps its [id] until it is over or gets worse.
class HealthWarning {
  const HealthWarning({
    required this.about,
    required this.id,
    required this.level,
  });

  final HealthPart about;
  final String id;
  final HealthState level;

  /// Leaves out what only a newer app knows.
  static List<HealthWarning> readAll(Object? json) => [
    for (final warning in (json as List? ?? const []).cast<Json>())
      if (HealthPart._read(warning['about']) case final about?)
        HealthWarning(
          about: about,
          id: warning['id'] as String,
          level: HealthState._read(warning['level']),
        ),
  ];
}

/// The backups in the second folder. [problem] is the server's word for what went wrong last.
typedef BackupCopy = ({DateTime? last, String? problem});

/// How the nightly backups of a server do.
class Backups {
  const Backups({
    this.last,
    this.problem,
    this.lastTest,
    this.testProblem,
    this.copy,
    this.lostFiles = 0,
  });

  factory Backups._fromJson(Json json) => Backups(
    last: _time(json['last']),
    problem: json['problem'] as String?,
    lastTest: _time(json['last_test']),
    testProblem: json['test_problem'] as String?,
    copy: switch (json['copy']) {
      final Json copy => (
        last: _time(copy['last']),
        problem: copy['problem'] as String?,
      ),
      _ => null,
    },
    lostFiles: json['lost_files'] as int,
  );

  static DateTime? _time(Object? text) =>
      text == null ? null : DateTime.parse(text as String);

  /// When the last good one was made.
  final DateTime? last;

  /// The server's word for why the last try failed, if it did.
  final String? problem;

  /// When one last passed the weekly test.
  final DateTime? lastTest;
  final String? testProblem;

  /// Null without a second folder.
  final BackupCopy? copy;

  /// How many shared files the server itself is missing.
  final int lostFiles;
}

/// How the machine of a server does. Null stands for what the machine does not say.
class MachineHealth {
  const MachineHealth({
    required this.at,
    this.files,
    this.database,
    this.isSameDisk = false,
    this.memory,
    this.processor,
    this.network,
    this.knowsBackups = false,
    this.backups,
    this.people = 0,
    this.streams = 0,
    this.warnings = const [],
  });

  factory MachineHealth.fromJson(Json json) {
    final calls = json['calls'] as Json;
    return MachineHealth(
      at: DateTime.parse(json['at'] as String),
      files: Space._read(json['files']),
      database: Space._read(json['database']),
      isSameDisk: json['same_disk'] as bool,
      memory: Space._read(json['memory']),
      processor: switch (json['processor']) {
        final Json it => (
          used: (it['used'] as num).toDouble(),
          state: HealthState._read(it['state']),
        ),
        _ => null,
      },
      network: switch (json['network']) {
        final Json it => (
          sent: (it['sent'] as num).round(),
          received: (it['received'] as num).round(),
          most: (it['most'] as num?)?.round(),
          state: HealthState._read(it['state']),
        ),
        _ => null,
      },
      knowsBackups: json.containsKey('backups'),
      backups: switch (json['backups']) {
        final Json it => Backups._fromJson(it),
        _ => null,
      },
      people: calls['people'] as int,
      streams: calls['streams'] as int,
      warnings: HealthWarning.readAll(json['warnings']),
    );
  }

  final DateTime at;
  final Space? files;
  final Space? database;

  /// Whether files and database share a disk.
  final bool isSameDisk;
  final Space? memory;

  /// In percent.
  final ({double used, HealthState state})? processor;
  final Network? network;

  /// False for a server from before it could tell.
  final bool knowsBackups;

  /// Null while they are off.
  final Backups? backups;
  final int people;
  final int streams;
  final List<HealthWarning> warnings;

  /// How bad the worst warning about these is.
  HealthState stateOf(Set<HealthPart> parts) => warnings
      .where((warning) => parts.contains(warning.about))
      .fold(
        HealthState.fine,
        (worst, warning) =>
            warning.level.index > worst.index ? warning.level : worst,
      );
}

/// How the machine did for 10 minutes.
class HealthRow {
  const HealthRow({
    required this.at,
    this.filesFree,
    this.databaseFree,
    this.memoryFree,
    this.sent,
    this.people,
  });

  factory HealthRow.fromJson(Json json) {
    int? number(String name) => (json[name] as num?)?.round();
    return HealthRow(
      at: DateTime.parse(json['at'] as String),
      filesFree: number('files_free'),
      databaseFree: number('database_free'),
      memoryFree: number('memory_free'),
      sent: number('sent'),
      people: number('people'),
    );
  }

  final DateTime at;
  final int? filesFree;
  final int? databaseFree;
  final int? memoryFree;

  /// Bytes a second.
  final int? sent;

  /// The most at once.
  final int? people;
}

/// How long until nothing is free, if it goes on as in [rows]. Null when nobody can tell
/// after so short a time, and when it lasts for more than a year.
Duration? tilFull(List<HealthRow> rows, int? Function(HealthRow row) free) {
  final known = [
    for (final row in rows)
      if (free(row) case final free?) (at: row.at, free: free),
  ];
  if (known.isEmpty) return null;
  final first = known.first, last = known.last;
  if (last.at.difference(first.at) < const Duration(days: 3)) return null;
  // The line that lies closest to all of them, so that no single file decides.
  final hours = [
    for (final one in known) one.at.difference(first.at).inMinutes / 60,
  ];
  final middle = hours.reduce((a, b) => a + b) / hours.length;
  final average = known.fold(0.0, (sum, one) => sum + one.free) / known.length;
  var both = 0.0, spread = 0.0;
  for (final (i, hour) in hours.indexed) {
    both += (hour - middle) * (known[i].free - average);
    spread += (hour - middle) * (hour - middle);
  }
  final change = both / spread;
  if (change >= 0) return null;
  final left = last.free / -change;
  return left > 365 * 24 ? null : Duration(minutes: (left * 60).round());
}
