import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/channel_copy/copied_files.dart';
import 'package:null9/channel_copy/pages.dart';
import 'package:null9/files/image_check.dart';

import 'page_check.dart';
import 'samples.dart';

const _picture = FileKind(
  Show.picture,
  'png',
  {'png'},
  facts: (format: ImageFormat.png, width: 40, height: 30),
);
const _other = FileKind.unknown;

CopyContent content({
  List<Message> messages = const [],
  Map<String, List<Message>> replies = const {},
  List<Pin> pins = const [],
  Map<String, CopiedFile> files = const {},
  String channel = 'netcode',
  String server = 'nullHybrid',
  String savedBy = 'Ann',
  String Function(String)? nameOf,
  bool isWhole = true,
}) => CopyContent(
  channel: channel,
  topic: 'Voice path',
  server: server,
  savedBy: savedBy,
  savedAt: DateTime(2026, 12, 30, 14, 31),
  timeZone: 'CET',
  largest: 100000000,
  messages: messages,
  replies: replies,
  pins: pins,
  files: files,
  nameOf: nameOf ?? (_) => 'Mako',
  isWhole: isWhole,
);

void main() {
  final day = DateTime(2026, 12, 30, 14, 2);

  test('one page for each month, and lists of what is in it', () {
    final pages = pagesOf(
      content(
        messages: [
          messageAt(1, DateTime(2026, 11, 3)),
          messageAt(2, day, replies: 1),
          messageAt(
            4,
            day,
            files: const [SharedFile(id: 'f', name: 'map.png', size: 1800000)],
          ),
        ],
        replies: {
          'm2': [messageAt(3, day, root: 'm2', body: 'Yes')],
        },
        pins: [
          Pin(messageAt(1, DateTime(2026, 11, 3)), by: 'ann', byName: 'Ann'),
          Pin(
            messageAt(3, day, root: 'm2'),
            by: 'ann',
            byName: 'Ann',
          ),
          // An answer from after the copy began.
          Pin(
            messageAt(9, day, root: 'm2'),
            by: 'ann',
            byName: 'Ann',
          ),
        ],
        files: const {'f': SavedFile('pictures', 'map.png', _picture)},
      ),
    );
    expect(pages.keys, {
      '2026-11.html', '2026-12.html', 'pins.html', 'threads.html', //
      'pictures.html', 'index.html',
    });
    final start = pages['index.html']!;
    expect(start, contains('<h1 dir="auto">netcode</h1>'));
    expect(start, contains('Ann saved it on 30 December 2026 at 14:31'));
    expect(start, contains('CET'));
    expect(start, contains('<a href="2026-12.html">December 2026</a>'));
    expect(start, contains('3 messages'));
    expect(start, contains('1 message<'));
    final december = pages['2026-12.html']!;
    expect(december, contains('<h2>Wednesday, 30 December</h2>'));
    expect(december, contains('1 answer in the thread'));
    expect(december, contains('id="m2"'));
    expect(
      december,
      contains(
        '<img src="pictures/map.png" alt="map.png" width="40" height="30" loading="lazy">',
      ),
    );
    expect(december, contains('map.png, 1.8 MB'));
    expect(december, contains('<a href="2026-11.html">November 2026</a>'));
    expect(pages['threads.html'], contains('<a href="2026-12.html#t2">'));
    expect(pages['pins.html'], contains('<a href="2026-11.html#m1">'));
    expect(pages['pins.html'], contains('<a href="2026-12.html#m3">'));
    expect(pages['pins.html'], isNot(contains('#m9')));
    pages.values.forEach(expectHarmless);
  });

  test('says what is not there, and why', () {
    final pages = pagesOf(
      content(
        messages: [
          messageAt(
            2,
            day,
            files: const [
              SharedFile(id: 'a', name: 'film.mkv', size: 300000000),
              SharedFile(id: 'b', name: 'gone.png', size: 3),
              SharedFile(id: 'c', name: 'later.png', size: 3),
              SharedFile(id: 'd', name: 'run.exe', size: 2000000),
            ],
          ),
        ],
        files: const {
          'a': MissingFile(WhyMissing.tooLarge),
          'b': MissingFile(WhyMissing.gone),
          'd': SavedFile('files', 'run.exe.saved', _other),
        },
        isWhole: false,
      ),
    );
    final month = pages['2026-12.html']!;
    expect(
      month,
      contains('film.mkv, 300 MB. Left out, because it is larger than 100 MB.'),
    );
    expect(
      month,
      contains('gone.png, 3 bytes. Not here, because it was deleted.'),
    );
    expect(
      month,
      contains(
        'later.png, 3 bytes. Not here, because the copy was stopped before.',
      ),
    );
    expect(
      month,
      contains(
        '<a href="files/run.exe.saved">run.exe.saved</a><span class="quiet">, 2.0 MB',
      ),
    );
    final start = pages['index.html']!;
    expect(start, contains('1 file is left out,'));
    expect(start, contains('This copy is not complete.'));
    expect(start, contains('only if you trust who sent it'));
    expect(pages['left-out.html'], contains('film.mkv'));
    pages.values.forEach(expectHarmless);
  });

  test('deleted messages show no more than in the app', () {
    final pages = pagesOf(
      content(
        messages: [
          messageAt(1, day, isDeleted: true, body: '', replies: 1),
          messageAt(3, day, isDeleted: true, body: ''),
          messageAt(
            4,
            day,
            authorId: deletedAccountId,
            author: 'Deleted account',
          ),
          messageAt(5, day, isEdited: true, body: 'five'),
          messageAt(6, day, isStream: true, body: 'Racing'),
          messageAt(
            7,
            day,
            isSavedCopy: true,
            body: 'Saved a copy of this channel',
          ),
        ],
        replies: {
          'm1': [messageAt(2, day, root: 'm1')],
        },
      ),
    );
    final month = pages['2026-12.html']!;
    expect('This message was deleted.'.allMatches(month), hasLength(1));
    expect(month, contains('id="m1"'));
    expect(month, isNot(contains('id="m3"')));
    expect(month, contains('Deleted account'));
    expect(month, contains('edited'));
    expect(month, contains('Stream: Racing'));
    expect(month, contains('saved a copy of this channel'));
  });

  test('formatting, mentions, reactions and links', () {
    const body =
        '**b** *i* `c<` <@0190f3c2-7b1e-7a10-8c55-3f2d9a7b6c01> '
        '[notes](https://a.example/n) https://b.example\n\n'
        '> q\n\n3. three\n\n- dot\n\n```\n<x>\n```';
    final month = pagesOf(
      content(
        messages: [
          messageAt(
            1,
            day,
            body: body,
            reactions: const [Reaction(emoji: '👍', count: 3)],
          ),
        ],
        nameOf: (_) => '<Mako>',
      ),
    )['2026-12.html']!;
    expect(month, contains('<strong>b</strong> <em>i</em> <code>c&lt;</code>'));
    expect(month, contains('<strong>@&lt;Mako&gt;</strong>'));
    expect(
      month,
      contains(
        '<a href="https://a.example/n" rel="noopener noreferrer">notes</a>'
        '<span class="quiet"> (https://a.example/n)</span>',
      ),
    );
    expect(
      month,
      contains(
        '<a href="https://b.example" rel="noopener noreferrer">https://b.example</a>',
      ),
    );
    expect(month, contains('<blockquote>'));
    expect(month, contains('<ol><li value="3">'));
    expect(month, contains('<ul><li>'));
    expect(month, contains('<pre><code>&lt;x&gt;'));
    expect(month, contains('👍 3'));
    expectHarmless(month);
  });

  group('nothing gets out of its place', () {
    const attacks = [
      '<script>alert(1)</script>',
      '"><img src=x onerror=alert(1)>',
      "' onmouseover='alert(1)",
      '</style><script src=//e.example/a.js></script>',
      '</title><svg onload=alert(1)>',
      '<!--',
      '-->',
      ']]>',
      '<![CDATA[',
      '&lt;script&gt;',
      '&#60;script>',
      '\u0000<script\u0000>',
      '\uFF1Cscript\uFF1E',
      '\u202E<b>',
      '<meta http-equiv="refresh" content="0;url=https://e.example">',
      '<base href="https://e.example/">',
      '<a href="javascript:alert(1)">x</a>',
      '[x](javascript:alert(1))',
      '[x](data:text/html,<script>1</script>)',
      '[x](https://e.example/"onclick="alert(1))',
      'https://e.example/"><script>1</script>',
      "https://e.example/'onclick='a",
      '![x](https://e.example/a.png)',
      '`</code><script>1</script>`',
      '```"><script>\n</code></pre><script>1</script>\n```',
      '> </blockquote><script>1</script>',
      '1. </li><script>1</script>',
      '<@"><script>1</script>>',
      '<img srcset="https://e.example/a 1x">',
      '\uD800<script>',
    ];

    for (final attack in attacks) {
      test(attack.replaceAll(RegExp('[^ -~]'), '?'), () {
        final file = SharedFile(id: 'f', name: attack, size: 1);
        final names = FileNames();
        final pages = pagesOf(
          content(
            channel: attack,
            server: attack,
            savedBy: attack,
            nameOf: (_) => attack,
            messages: [
              messageAt(
                1,
                day,
                body: '$attack <@0190f3c2-7b1e-7a10-8c55-3f2d9a7b6c01>', //
                author: attack,
                replies: 1,
                files: [
                  file,
                  SharedFile(id: 'g', name: attack, size: 1),
                  SharedFile(id: 'h', name: attack, size: 1),
                ],
                reactions: [Reaction(emoji: attack, count: 1)],
              ),
              messageAt(3, day, body: attack, author: attack, isStream: true),
              messageAt(
                4,
                day,
                body: attack,
                author: attack,
                isSavedCopy: true,
              ),
            ],
            replies: {
              'm1': [
                messageAt(2, day, body: attack, author: attack, root: 'm1'),
              ],
            },
            pins: [
              Pin(
                messageAt(1, day, body: attack, author: attack),
                by: 'x',
                byName: attack,
              ),
            ],
            files: {
              'f': SavedFile(
                'pictures',
                names.nameFor(attack, _picture),
                _picture,
              ),
              'g': SavedFile('files', names.nameFor(attack, _other), _other),
              'h': const MissingFile(WhyMissing.tooLarge),
            },
          ),
        );
        expect(pages, hasLength(7));
        pages.values.forEach(expectHarmless);
      });
    }
  });
}
