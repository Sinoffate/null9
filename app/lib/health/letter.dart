import 'dart:convert';

import 'machine_health.dart';

/// What Null9 fills in on the page for whoever has to keep the machine going. Everything else
/// on it is a line to write on by hand.
class Letter {
  const Letter({
    required this.address,
    required this.servers,
    required this.day,
    this.health,
  });

  final String address;
  final List<String> servers;
  final DateTime day;

  /// Null if the server didn't say.
  final MachineHealth? health;

  static const title = "If I can't look after it";

  static const steps = [
    ('docker compose ps', 'shows what runs'),
    ('docker compose up -d', 'starts everything'),
    ('docker compose logs --tail 50', 'shows what went wrong'),
  ];

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July', //
    'August', 'September', 'October', 'November', 'December',
  ];

  static String _dayText(DateTime day) =>
      '${day.day} ${_months[day.month - 1]} ${day.year}';

  String get about =>
      'This is about Null9 at $address'
      '${servers.isEmpty ? '' : ', with ${_listed(servers)}'}. '
      'Printed on ${_dayText(day)}.';

  static String _listed(List<String> names) => names.length == 1
      ? names.single
      : '${names.take(names.length - 1).join(', ')} and ${names.last}';

  /// Null where the server can't tell.
  String? get backups {
    final health = this.health;
    if (health == null || !health.knowsBackups) return null;
    final backups = health.backups;
    if (backups == null) return 'None are made by Null9.';
    return [
      'Every night, on this machine'
          '${backups.copy == null ? '' : ', and in a second folder'}.',
      switch (backups.last) {
        final last? => 'The last good one is from ${_dayText(last.toLocal())}.',
        null => 'None has worked yet.',
      },
    ].join(' ');
  }

  /// The gaps, by the heading that they stand under.
  List<(String heading, String? text, List<String> gaps)> get parts => [
    (
      'Where it runs',
      null,
      ['The machine, and where it stands', 'Who can get to it'],
    ),
    (
      'What has to be paid, and when',
      null,
      ['The name $address, at', 'The machine or the power, at'],
    ),
    ('Backups', backups, ['A copy somewhere else is at']),
  ];

  static const helpers = ['Name', 'How to reach them'];
  static const warning = 'Write no password here.';
  static const guide =
      'The guide is at github.com/Sinoffate/null9, "Self-hosting".';

  /// One sheet for a browser to print. It loads nothing and runs nothing.
  String toHtml() {
    String text(String words) => const HtmlEscape().convert(words);
    String gaps(List<String> labels) =>
        '<div class="gaps">${labels.map((label) => '<p class="gap">${text(label)}</p>').join()}</div>';
    return '''
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
<meta name="viewport" content="width=device-width">
<title>${text(title)}</title>
<style>
@page { margin: 16mm; }
body { max-width: 180mm; margin: 0 auto; padding: 4mm; color: #000; background: #fff;
  font: 11pt/1.45 sans-serif; overflow-wrap: anywhere; }
h1 { font-size: 18pt; margin: 0 0 3mm; }
h2 { font-size: 12pt; margin: 6mm 0 1mm; }
p { margin: 0 0 2mm; }
.gaps { display: flex; gap: 8mm; }
.gap { flex: 1; padding-bottom: 9mm; border-bottom: 1px solid #000; font-size: 9pt; }
code { font-family: monospace; }
</style>
</head>
<body>
<h1>${text(title)}</h1>
<p>${text(about)}</p>
${[for (final (heading, words, labels) in parts) '<h2>${text(heading)}</h2>\n${words == null ? '' : '<p>${text(words)}</p>\n'}${gaps(labels)}'].join('\n')}
<h2>First steps on the machine, in the folder of Null9</h2>
<ol>
${[for (final (command, what) in steps) '<li><code>${text(command)}</code> ${text(what)}</li>'].join('\n')}
</ol>
<h2>Who can help</h2>
${gaps(helpers)}
<p><strong>${text(warning)}</strong> ${text(guide)}</p>
</body>
</html>
''';
  }
}
