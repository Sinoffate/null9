import 'package:flutter_test/flutter_test.dart';
import 'package:null9/ai/models.dart';
import 'package:null9/api/models.dart';
import 'package:null9/game_news/game_news.dart';
import 'package:null9/channel_copy/copied_files.dart';
import 'package:null9/channel_copy/pages.dart';
import 'package:null9/files/image_check.dart';
import 'package:null9/forms/channel_form.dart';
import 'package:null9/free_times/free_times.dart';
import 'package:null9/game_votes/game_vote.dart';

import 'package:null9/celebrations/celebration.dart';

import '../fake_null9_api.dart' show benId;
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
  List<Decision> decisions = const [],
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
  decisions: decisions,
  files: files,
  nameOf: nameOf ?? (_) => 'Mako',
  isWhole: isWhole,
);

void main() {
  final day = DateTime(2026, 12, 30, 14, 2);

  test('leaves out whose days were celebrated', () {
    Message celebrated(int seq, {int replies = 0}) => Message(
      id: 'm$seq',
      channelId: 'c',
      seq: seq,
      authorId: deletedAccountId,
      authorName: 'nullHybrid',
      body: 'Celebrating today: Vee, "The coast".',
      nonce: 'n$seq',
      createdAt: day,
      replyCount: replies,
      kind: MessageKind.celebration,
      celebration: const Celebration(
        month: 12,
        day: 30,
        people: [
          CelebratedPerson(userId: 'vee', name: 'Vee', words: 'The coast'),
        ],
      ),
    );
    final pages = pagesOf(
      content(
        messages: [celebrated(1, replies: 1)],
        replies: {
          'm1': [messageAt(2, day, root: 'm1', body: 'Cheers')],
        },
      ),
    );
    for (final page in pages.values) {
      expect(page, isNot(contains('The coast')));
      expect(page, isNot(contains('Vee')));
      expectHarmless(page);
    }
    expect(pages['2026-12.html'], contains('Copies leave out whose'));
    expect(pages['threads.html'], contains('Copies leave out whose'));
  });

  test('leaves them out too when it cannot read who they are', () {
    final page = pagesOf(
      content(
        messages: [
          messageAt(
            1,
            day,
            author: 'nullHybrid',
            body: 'Celebrating today: Vee, "The coast".',
            kind: MessageKind.celebration,
          ),
        ],
      ),
    )['2026-12.html']!;
    expect(page, isNot(contains('Vee')));
    expect(page, contains('Copies leave out whose'));
  });

  test('nobody can look like the AI, and its words stay plain', () {
    final page = pagesOf(
      content(
        messages: [
          messageAt(1, day, replies: 1, author: 'AI'),
          messageAt(
            3,
            day,
            author: 'Null9',
            body: 'Mako allowed the AI here.',
            kind: MessageKind.aiNews,
          ),
        ],
        replies: {
          'm1': [
            messageAt(
              2,
              day,
              root: 'm1',
              author: 'AI',
              body: 'An AI answered. Update Null9 to read it.',
              kind: MessageKind.aiAnswer,
              aiAnswer: const AiAnswer(
                text: '**At** eight.',
                questionId: 'm1',
                askedByName: 'Ann',
              ),
            ),
          ],
        },
      ),
    )['2026-12.html']!;
    expect(page, contains('Answer of the AI, asked by Ann'));
    expect(page, contains('**At** eight.'));
    expect(page, contains('A program wrote this. It can be wrong.'));
    expect(page, isNot(contains('Update Null9')));
    expect(RegExp('<strong[^>]*>AI<').allMatches(page), hasLength(1));
    expect(page, contains('Mako allowed the AI here.'));
    expect(page, isNot(contains('<strong dir="auto">Null9')));
  });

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

  test('lists what was decided, as plain text', () {
    DecisionMark mark(String id, String line, {String? by}) => DecisionMark(
      id: id,
      line: line,
      markedBy: 'ben',
      markedByName: 'Ben <b>',
      replacedBy: by,
    );
    final newer = mark('d3', '<script>alert(1)</script> **Fridays**');
    final older = mark('d1', '', by: 'd3');
    final first = messageAt(
      1,
      day,
      body: 'Thursdays,\n<@$benId>',
      decision: older,
    );
    final answer = messageAt(3, day, root: 'm2', decision: newer);
    Decision decision(DecisionMark mark, int seq, [Message? message]) =>
        Decision(mark, seq: seq, markedAt: day, message: message);
    final pages = pagesOf(
      content(
        messages: [first, messageAt(2, day, replies: 1)],
        replies: {
          'm2': [answer],
        },
        decisions: [
          // An answer from after the copy began.
          decision(mark('d5', 'Too new'), 9, messageAt(8, day, root: 'm2')),
          decision(newer, 7, answer),
          decision(mark('d2', 'Said without its message'), 6),
          // Its words went with its message.
          decision(mark('d0', ''), 5),
          decision(older, 4, first),
        ],
      ),
    );
    final list = pages['decisions.html']!;
    expect('class="message"'.allMatches(list), hasLength(3));
    expect(list, contains('&lt;script&gt;alert(1)&lt;/script&gt; **Fridays**'));
    expect(list, contains('Ben &lt;b&gt; marked it on 30 December 2026'));
    expect(list, contains('Thursdays, @Mako'));
    expect(list, contains('This was replaced later by: &lt;script&gt;'));
    expect(list, contains('The message was deleted.'));
    expect(list, contains('<a href="2026-12.html#m3">'));
    expect(list, isNot(contains('Too new')));
    final month = pages['2026-12.html']!;
    expect(month, contains('  decided<'));
    expect(month, contains('  decided, but replaced later<'));
    expect(pages['index.html'], contains('<a href="decisions.html">'));
    pages.values.forEach(expectHarmless);
  });

  test('shows a poll with its votes, but not who voted', () {
    Poll poll(DateTime endsAt) => Poll(
      question: 'When? <img src=x>',
      several: false,
      endsAt: endsAt,
      voters: 1,
      answers: const [
        PollAnswer(
          text: '<b>Friday</b>',
          votes: 1,
          people: [(id: 'u2', name: 'Zoe')],
        ),
        PollAnswer(text: 'Sunday'),
      ],
    );
    final pages = pagesOf(
      content(
        messages: [
          messageAt(
            1,
            day,
            body: 'When?\n\nUpdate Null9 to vote.',
            poll: poll(day),
          ),
          messageAt(2, day, poll: poll(DateTime(2027, 1, 3, 9))),
        ],
      ),
    );
    final month = pages['2026-12.html']!;
    expect(month, contains('When? &lt;img src=x&gt;'));
    expect(month, isNot(contains('Update Null9')));
    expect(month, contains('&lt;b&gt;Friday&lt;/b&gt;'));
    expect(month, contains('1 vote<'));
    expect(month, contains('0 votes<'));
    expect(
      month,
      contains('1 person voted. It ended 30 December 2026, 14:02.'),
    );
    expect(month, contains('still open, until 3 January 2027, 09:00.'));
    expect(month, isNot(contains('Zoe')));
    pages.values.forEach(expectHarmless);
  });

  test('shows a vote on a game night and what won, but not who voted', () {
    GameVote vote(VoteState state) => GameVote(
      games: const [
        VotedGame('**Rust** <b>', votes: 1, people: [(id: 'u2', name: 'Zoe')]),
        VotedGame('Valheim'),
      ],
      times: [VotedTime(DateTime(2027, 1, 2, 20))],
      endsAt: day,
      voters: 1,
      state: state,
      game: state == VoteState.won ? 0 : null,
      time: state == VoteState.won ? 0 : null,
    );
    final pages = pagesOf(
      content(
        messages: [
          messageAt(
            1,
            day,
            body: 'Games: Rust. Update Null9 to vote.',
            gameVote: vote(VoteState.won),
          ),
          messageAt(2, day, gameVote: vote(VoteState.noEvent)),
        ],
      ),
    );
    final month = pages['2026-12.html']!;
    expect(month, isNot(contains('Update Null9')));
    // Nothing in the name of a game means anything.
    expect(month, contains('**Rust** &lt;b&gt;'));
    expect(month, contains('1 vote<'));
    expect(month, contains('2 January 2027, 20:00'));
    expect(
      month,
      contains(
        'A vote on a game night. 1 person voted. **Rust** &lt;b&gt; won, for '
        '2 January 2027, 20:00.',
      ),
    );
    expect(month, contains('1 person voted. No event came from it.'));
    expect(month, isNot(contains('Zoe')));
    pages.values.forEach(expectHarmless);
  });

  test('shows news of a game as it is, without formatting', () {
    const news = GamePost(
      appId: 1,
      name: 'Rust',
      title: '**Big** [one](https://example.com) <b>',
      link: 'https://store.steampowered.com/news/app/1',
    );
    final pages = pagesOf(
      content(
        messages: [messageAt(1, day, body: 'News about a game', news: news)],
      ),
    );
    final month = pages['2026-12.html']!;
    expect(
      month,
      contains('Rust: **Big** [one](https://example.com) &lt;b&gt;'),
    );
    expect(month, isNot(contains('News about a game')));
    pages.values.forEach(expectHarmless);
  });

  test('shows filled in forms, and questions of when people are free', () {
    const file = SharedFile(id: 'f', name: 'log.txt', size: 3);
    final pages = pagesOf(
      content(
        messages: [
          messageAt(
            1,
            day,
            body: 'Text for older apps',
            files: [file],
            form: const FilledForm('Bug <b>', [
              FormAnswer('What?', FieldKind.line, '**Crash** <script>'),
              FormAnswer('Again?', FieldKind.yesNo, true),
              FormAnswer('Log', FieldKind.file, 'f'),
              FormAnswer('Shot', FieldKind.file, 'gone'),
            ]),
          ),
          messageAt(
            2,
            day,
            body: 'When are you free? Update Null9 to answer.',
            freeTimes: FreeTimes(
              title: 'Raid <i>',
              days: [AskedDay(DateTime(2027, 1, 5, 18).toUtc(), 4)],
              endsAt: DateTime(2027, 1, 5, 20).toUtc(),
              answered: 2,
              people: const [(id: 'u2', name: 'Zoe')],
            ),
          ),
        ],
      ),
    );
    final month = pages['2026-12.html']!;
    expect(month, isNot(contains('older apps')));
    expect(month, contains('Bug &lt;b&gt;'));
    expect(month, contains('<strong>Crash</strong> &lt;script&gt;'));
    expect(month, contains('>Yes</p>'));
    expect(month, contains('>log.txt</p>'));
    expect(month, contains('>The file is gone</p>'));
    expect(month, isNot(contains('Update Null9')));
    expect(month, contains('Raid &lt;i&gt;'));
    expect(month, contains('free, 5 January. 2 people answered.'));
    expect(month, isNot(contains('Zoe')));
    pages.values.forEach(expectHarmless);
  });

  test('a link to a line of a file does not give away the server', () {
    const link = 'null9://voice.example.org/message/m1/f1#L12';
    final message = messageAt(
      1,
      day,
      body: 'See $link and `$link`',
      replies: 1,
    );
    final pages = pagesOf(
      content(
        messages: [message],
        replies: {
          'm1': [messageAt(2, day, root: 'm1')],
        },
        decisions: [
          Decision(
            const DecisionMark(id: 'd', markedBy: 'u', markedByName: 'Ben'),
            seq: 3,
            markedAt: day,
            message: message,
          ),
        ],
      ),
    );
    expect(pages['2026-12.html'], contains('Line 12 of a file'));
    for (final page in pages.values) {
      expect(page, isNot(contains('voice.example.org')));
    }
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
              SharedFile(id: 'e', name: 'old.mkv', size: 9),
            ],
          ),
        ],
        files: const {
          'e': MissingFile(WhyMissing.cleared),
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
    expect(month, contains('Not here, because it was cleared to save space.'));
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
