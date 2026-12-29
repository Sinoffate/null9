/// A version of the app, such as 0.3.0, or a test version on the way to it, such as
/// 0.3.0-test.57.
class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch, [this.test]);

  static final _pattern = RegExp(
    r'^(\d{1,5})\.(\d{1,5})\.(\d{1,5})'
    r'(?:-test\.(\d{1,5}))?$',
  );

  /// Null unless [text] is exactly in one of these two forms, so that nothing else from the
  /// network can pass for a version.
  static AppVersion? tryParse(String text) {
    final match = _pattern.firstMatch(text);
    if (match == null) return null;
    return AppVersion(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
      switch (match[4]) {
        final test? => int.parse(test),
        null => null,
      },
    );
  }

  final int major;
  final int minor;
  final int patch;

  /// The number of a test version. Null for a stable one.
  final int? test;

  bool get isTest => test != null;

  @override
  int compareTo(AppVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    // Test versions come before the stable one that they lead to.
    return switch ((test, other.test)) {
      (null, null) => 0,
      (null, _) => 1,
      (_, null) => -1,
      (final mine?, final theirs?) => mine.compareTo(theirs),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, test);

  @override
  String toString() =>
      '$major.$minor.$patch${test == null ? '' : '-test.$test'}';
}

enum NoteKind { heading, item, paragraph }

/// One heading, list item or paragraph, always shown as plain text.
typedef Note = ({NoteKind kind, String text});

/// A version and what changed in it.
class Release {
  const Release({required this.version, required this.notes, this.label});

  final AppVersion version;

  /// The date, or a remark such as "not released yet".
  final String? label;
  final List<Note> notes;

  /// Only the notes that come with an app can be about a version that is not out.
  bool get isReleased =>
      !(label?.toLowerCase().contains('not released') ?? false);
}

/// Reads a changelog with a `## 0.3.0 - 2027-01-31` heading for each version.
List<Release> parseChangelog(String text) {
  final releases = <Release>[];
  final heading = RegExp(r'^## (\S+)(?: - (.+))?$', multiLine: true);
  final headings = heading.allMatches(text).toList();
  for (final (index, match) in headings.indexed) {
    final version = AppVersion.tryParse(match[1]!);
    if (version == null) {
      throw FormatException('Not a version: ${match[1]}');
    }
    final end = index + 1 < headings.length
        ? headings[index + 1].start
        : text.length;
    releases.add(
      Release(
        version: version,
        label: match[2],
        notes: parseNotes(text.substring(match.end, end)),
      ),
    );
  }
  return releases;
}

/// Splits Markdown into headings, list items and paragraphs. Any other markup
/// stays as typed.
List<Note> parseNotes(String text) {
  final notes = <Note>[];
  final heading = RegExp(r'^#{1,6}\s+(.+)$');
  final item = RegExp(r'^[-*]\s+(.+)$');
  var continues = false;
  for (final line in text.split('\n').map((line) => line.trim())) {
    if (line.isEmpty) {
      continues = false;
    } else if (heading.firstMatch(line) case final match?) {
      notes.add((kind: NoteKind.heading, text: match[1]!));
      continues = false;
    } else if (item.firstMatch(line) case final match?) {
      notes.add((kind: NoteKind.item, text: match[1]!));
      continues = true;
    } else if (continues) {
      final last = notes.removeLast();
      notes.add((kind: last.kind, text: '${last.text} $line'));
    } else {
      notes.add((kind: NoteKind.paragraph, text: line));
      continues = true;
    }
  }
  return notes;
}
