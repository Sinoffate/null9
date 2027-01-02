import '../ai/models.dart';
import '../api/models.dart';
import '../files/file_list.dart' show sizeText;
import '../files/image_check.dart';
import '../files/line_link.dart';
import '../forms/channel_form.dart';
import '../free_times/free_times.dart';
import '../players/player_ask.dart';
import '../game_votes/game_vote.dart';
import '../free_times/free_words.dart' show daysText;
import '../message_body/markup.dart';
import '../screens/mentions.dart' show readMentions;
import '../screens/parts.dart' show dayInWords;
import '../state/streams.dart' show streamTitle;
import 'copied_files.dart';
import 'page_text.dart';

/// Everything that goes into the pages of a copy.
class CopyContent {
  const CopyContent({
    required this.channel,
    required this.topic,
    required this.server,
    required this.savedBy,
    required this.savedAt,
    required this.timeZone,
    required this.largest,
    required this.messages,
    required this.replies,
    required this.pins,
    this.decisions = const [],
    required this.files,
    required this.nameOf,
    required this.isWhole,
  });

  final String channel;
  final String topic;
  final String server;
  final String savedBy;
  final DateTime savedAt;

  /// As the system calls it.
  final String timeZone;

  /// Files with more bytes were left out. Null for no limit.
  final int? largest;

  /// Those outside of threads, oldest first.
  final List<Message> messages;

  /// The threads, by the message that started each.
  final Map<String, List<Message>> replies;
  final List<Pin> pins;

  /// The newest first.
  final List<Decision> decisions;

  /// What became of each file, by its id.
  final Map<String, CopiedFile> files;
  final String Function(String userId) nameOf;

  /// Whether nothing is still to come.
  final bool isWhole;
}

/// All pages of a copy, by their names. The first page is `index.html`.
Map<String, String> pagesOf(CopyContent content) => _Pages(content).all();

/// Such as "1,204".
String numberText(int count) =>
    '$count'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');

/// Such as "1,204 messages".
String countText(int count, String one, [String? many]) =>
    '${numberText(count)} ${count == 1 ? one : many ?? '${one}s'}';

String _two(int number) => '$number'.padLeft(2, '0');
String _time(DateTime at) => '${_two(at.hour)}:${_two(at.minute)}';

const _weekdays = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', //
  'Sunday',
];

/// Such as "December 2026".
String _month(DateTime at) =>
    dayInWords(at, withYear: true).split(' ').skip(1).join(' ');

/// The page of the month of a message.
String _pageOf(DateTime at) => '${at.year}-${_two(at.month)}.html';

final _lineLink = RegExp(LineLink.pattern);

/// A link to a line of a file holds the address of the server, and leads nowhere from here.
Html _text(String text) => Html.text(
  text.replaceAllMapped(
    _lineLink,
    (link) => '${lineText(LineLink.parse(link[0]!)!.line)} of a file',
  ),
);
Html _quiet(String text) =>
    Html.tag(Tag.span, [_text(text)], className: 'quiet');

class _Pages {
  _Pages(this.content);

  final CopyContent content;

  /// How many months the first page shows before it folds the others away.
  static const _openMonths = 12;

  late final _shown = [
    for (final message in content.messages)
      if (!message.isDeleted || message.replyCount > 0) message,
  ];
  late final _months = () {
    final months = <String, List<Message>>{};
    for (final message in _shown) {
      (months[_pageOf(message.createdAt)] ??= []).add(message);
    }
    return months;
  }();

  late final _byId = {for (final message in _shown) message.id: message};

  /// The ids of all messages that are here, answers too.
  late final _here = {
    for (final root in _shown)
      for (final message in [root, ..._repliesTo(root)]) message.id,
  };

  /// Only those of messages that are here. Others can be older, or newer answers.
  late final _pinned = [
    for (final pin in content.pins)
      if (_here.contains(pin.message.id)) pin,
  ];

  /// The same for decisions, but one can say something without its message.
  late final _decided = [
    for (final one in content.decisions)
      if (one.message == null || _here.contains(one.message!.id))
        if (_titleOf(one) case final title?) (decision: one, title: title),
  ];

  /// What was decided, on one line. Null if its words went with its message.
  String? _titleOf(Decision decision) {
    if (decision.mark.line.isNotEmpty) return decision.mark.line;
    final message = decision.message;
    if (message == null) return null;
    final words = readMentions(
      message.words,
      content.nameOf,
    ).replaceAll(RegExp(r'\s+'), ' ').trim();
    if (words.isNotEmpty) return words;
    return message.files.firstOrNull?.name ?? 'A message without words';
  }

  List<Message> _repliesTo(Message root) => [
    for (final reply in content.replies[root.id] ?? const <Message>[])
      if (!reply.isDeleted) reply,
  ];

  /// Every file, with the message that has it and the one on whose page it is.
  late final _files = [
    for (final root in _shown)
      for (final message in [root, ..._repliesTo(root)])
        for (final file in message.files) (file: file, message: message),
  ];

  Map<String, String> all() {
    final pages = <String, String>{};
    final names = _months.keys.toList();
    for (final (at, name) in names.indexed) {
      final messages = _months[name]!;
      pages[name] = _page(_month(messages.first.createdAt), [
        for (final other in [at - 1, at + 1])
          if (other >= 0 && other < names.length)
            Html.local(names[other], [
              _text(_month(_months[names[other]]!.first.createdAt)),
            ]),
      ], _days(messages));
    }

    final threads = [
      for (final root in _shown)
        if (_repliesTo(root).isNotEmpty) root,
    ];
    final pictures = [
      for (final one in _files)
        if (content.files[one.file.id] case SavedFile(
          kind: FileKind(show: Show.picture),
        ))
          one,
    ];
    final others = [
      for (final one in _files)
        if (content.files[one.file.id]
            case SavedFile(kind: FileKind(:final show))
            when show != Show.picture)
          one,
    ];
    final missing = [
      for (final one in _files)
        if (content.files[one.file.id] is! SavedFile) one,
    ];
    final lists = <(String, String, int, List<Html> Function())>[
      ('pins.html', 'Pins', _pinned.length, _pins),
      ('decisions.html', 'Decisions', _decided.length, _decisions),
      (
        'threads.html',
        'Threads',
        threads.length,
        () => [for (final root in threads) _thread(root)],
      ),
      (
        'pictures.html',
        'Pictures',
        pictures.length,
        () => [for (final one in pictures) _listed(one.file, one.message)],
      ),
      (
        'files.html',
        'Other files',
        others.length,
        () => [for (final one in others) _listed(one.file, one.message)],
      ),
      (
        'left-out.html',
        'Files that are not here',
        missing.length,
        () => [for (final one in missing) _listed(one.file, one.message)],
      ),
    ];
    for (final (name, title, count, body) in lists) {
      if (count > 0) pages[name] = _page(title, const [], body());
    }
    pages['index.html'] = _start([
      for (final (name, title, count, _) in lists)
        if (count > 0) (name: name, title: title, count: count),
    ]);
    return pages;
  }

  String _page(String title, List<Html> others, List<Html> body) => pageOf(
    title: '$title, ${content.channel}',
    body: [
      Html.tag(Tag.nav, [
        Html.local('index.html', [_text(content.channel)]),
        ...others,
      ]),
      Html.tag(Tag.h1, [_text(title)]),
      ...body,
    ],
  );

  Html _row(Html left, String right) =>
      Html.tag(Tag.div, [left, _quiet(right)], className: 'row');

  String _start(List<({String name, String title, int count})> lists) {
    final saved = content.savedAt;
    final by = content.savedBy;
    final months = [
      for (final MapEntry(key: page, value: messages)
          in _months.entries.toList().reversed)
        _row(
          Html.local(page, [_text(_month(messages.first.createdAt))]),
          countText(
            messages.fold(
              0,
              (sum, one) =>
                  sum + (one.isDeleted ? 0 : 1) + _repliesTo(one).length,
            ),
            'message',
          ),
        ),
    ];
    final tooLarge = _files
        .where(
          (one) => switch (content.files[one.file.id]) {
            MissingFile(why: WhyMissing.tooLarge) => true,
            _ => false,
          },
        )
        .length;
    Html note(String start, String rest, [Html more = Html.nothing]) =>
        Html.tag(Tag.p, [
          Html.tag(Tag.strong, [_text(start)]),
          _text(' $rest'),
          more,
        ]);
    return pageOf(
      title: content.channel,
      body: [
        Html.tag(Tag.h1, [_text(content.channel)], isTyped: true),
        if (content.topic.isNotEmpty)
          Html.tag(Tag.p, [_text(content.topic)], isTyped: true),
        Html.tag(Tag.p, [
          _text(
            'A copy of a channel on ${content.server}. $by saved it on '
            '${dayInWords(saved, withYear: true)} at ${_time(saved)}, as $by '
            'could read it then. All times are those of the device that saved '
            "it (${content.timeZone}). What was deleted or changed after that isn't "
            'in here.',
          ),
        ], className: 'quiet'),
        if (!content.isWhole)
          Html.tag(Tag.div, [
            note(
              'This copy is not complete.',
              'It was stopped, or the channel could not be read any more.',
            ),
          ], className: 'box'),
        Html.tag(Tag.h2, [_text('Messages')]),
        if (months.isEmpty) Html.tag(Tag.p, [_text('None.')]),
        ...months.take(_openMonths),
        if (months.length > _openMonths)
          Html.tag(Tag.details, [
            Html.tag(Tag.summary, [_text('Before that')]),
            ...months.skip(_openMonths),
          ]),
        if (lists.isNotEmpty) Html.tag(Tag.h2, [_text('In it')]),
        for (final (:name, :title, :count) in lists)
          _row(Html.local(name, [_text(title)]), numberText(count)),
        Html.tag(Tag.div, [
          if (tooLarge > 0)
            note(
              tooLarge == 1
                  ? '1 file is left out,'
                  : '${numberText(tooLarge)} files are left out,',
              'because ${tooLarge == 1 ? 'it is' : 'they are'} larger than '
              '${sizeText(content.largest ?? 0)}. ',
              Html.local('left-out.html', [
                _text(tooLarge == 1 ? 'Which one' : 'Which ones'),
              ]),
            ),
          note('To search,', 'open a month and press Ctrl+F.'),
          note(
            'Files that end in .saved',
            'open nothing by a double click, because Null9 does not know what '
                'they are. To use one, take .saved off its name, but only if you '
                'trust who sent it.',
          ),
          note(
            'Not in here:',
            "profile pictures, a server's own emoji, previews of links, who reacted or "
                'voted, when each person is free, tasks, and events that were posted in the '
                'channel.',
          ),
        ], className: 'box'),
      ],
    );
  }

  List<Html> _days(List<Message> messages) {
    final parts = <Html>[];
    int? day;
    for (final message in messages) {
      final at = message.createdAt;
      if (at.day != day) {
        day = at.day;
        parts.add(
          Html.tag(Tag.h2, [
            _text('${_weekdays[at.weekday - 1]}, ${dayInWords(at)}'),
          ]),
        );
      }
      parts.add(_message(message));
    }
    return parts;
  }

  Html _message(Message message) {
    final replies = _repliesTo(message);
    return Html.tag(
      Tag.div,
      [
        _head(message, _time(message.createdAt)),
        ..._body(message),
        if (replies.isNotEmpty)
          Html.tag(
            Tag.details,
            [
              Html.tag(Tag.summary, [
                _text('${countText(replies.length, 'answer')} in the thread'),
              ]),
              for (final reply in replies)
                Html.tag(
                  Tag.div,
                  [
                    _head(
                      reply,
                      _isSameDay(reply, message)
                          ? _time(reply.createdAt)
                          : _when(reply.createdAt),
                    ),
                    ..._body(reply),
                  ],
                  className: 'message',
                  id: 'm${reply.seq}',
                ),
            ],
            className: 'thread',
            id: 't${message.seq}',
          ),
      ],
      className: 'message',
      id: 'm${message.seq}',
    );
  }

  static bool _isSameDay(Message a, Message b) =>
      dayInWords(a.createdAt, withYear: true) ==
      dayInWords(b.createdAt, withYear: true);
  static String _when(DateTime at) =>
      '${dayInWords(at, withYear: true)}, ${_time(at)}';

  Html _head(Message message, String when) => Html.tag(Tag.div, [
    // Anyone can call themselves "AI", so only an answer has these words, and no name.
    if (message.kind.isPost)
      Html.tag(Tag.strong, [_text(message.authorName)], isTyped: true)
    else if (message.aiAnswer case final answer?)
      _quiet('Answer of the AI, asked by ${answer.askedByName ?? 'someone'}'),
    _quiet(
      '  $when${message.isEdited && !message.isDeleted ? '  edited' : ''}'
      '${message.isPinned ? '  pinned' : ''}'
      '${switch (message.decision) {
        null => '',
        DecisionMark(replacedBy: null) => '  decided',
        _ => '  decided, but replaced later',
      }}',
    ),
  ]);

  /// In place of whose days they were. People can take themselves out of the message at any
  /// time, and nobody could do that in a copy.
  static const _celebrated =
      "Celebrated people's days. Copies leave out whose, and their words.";

  List<Html> _body(Message message) => [
    if (message.isDeleted)
      Html.tag(Tag.p, [_quiet('This message was deleted.')])
    else if (message.aiAnswer case final answer?)
      Html.tag(Tag.div, [
        Html.tag(Tag.p, [_text(answer.text)], isTyped: true),
        Html.tag(Tag.p, [_quiet('A program wrote this. It can be wrong.')]),
      ], className: 'box')
    else if (!message.kind.isPost)
      Html.tag(Tag.p, [_quiet(message.body)], isTyped: true)
    else if (message.isSavedCopy)
      Html.tag(Tag.p, [_quiet('saved a copy of this channel')])
    else if (message.kind == MessageKind.celebration)
      Html.tag(Tag.p, [_quiet(_celebrated)])
    else if (message.isStream)
      Html.tag(Tag.p, [
        _text(
          '${message.isVideo ? 'Video' : 'Stream'}: ${streamTitle(message)}',
        ),
      ], isTyped: true)
    else if (message.news case final news?)
      // A stranger wrote it, so none of it means anything.
      Html.tag(Tag.p, [_text(news.words)], isTyped: true)
    else if (message.gameVote case final vote?)
      _gameVote(vote)
    else if (message.form case final form?)
      _form(message, form)
    else ...[
      for (final block in parseMessage(message.words)) _block(block),
      if (message.poll case final poll?) _poll(poll),
      if (message.freeTimes case final times?) _freeTimes(times),
      if (message.players case final ask?) _players(ask),
    ],
    for (final file in message.files) _file(file),
    if (message.reactions.isNotEmpty)
      Html.tag(Tag.p, [
        _quiet(
          [for (final one in message.reactions) '${one.emoji} ${one.count}']
              .join('   '),
        ),
      ]),
  ];

  /// The answers as they were then.
  Html _poll(Poll poll) {
    final isOver = poll.isEnded || !content.savedAt.isBefore(poll.endsAt);
    return Html.tag(Tag.div, [
      for (final answer in poll.answers)
        Html.tag(Tag.div, [
          Html.tag(Tag.span, [_text(answer.text)], isTyped: true),
          _quiet(countText(answer.votes, 'vote')),
        ], className: 'row'),
      Html.tag(Tag.p, [
        _quiet(
          'A poll. ${countText(poll.voters, 'person', 'people')} voted. '
          '${isOver ? 'It ended' : 'It was still open, until'} '
          '${_when(poll.endsAt)}.',
        ),
      ]),
    ], className: 'box');
  }

  /// Nothing in the name of a game means anything.
  Html _gameVote(GameVote vote) {
    Html row(String text, int votes) => Html.tag(Tag.div, [
      Html.tag(Tag.span, [_text(text)], isTyped: true),
      _quiet(countText(votes, 'vote')),
    ], className: 'row');
    final result = switch (vote) {
      GameVote(state: VoteState.won, :final game?, :final time?) =>
        '${vote.games[game].name} won, for '
            '${_when(vote.times[time].startsAt)}.',
      GameVote(state: VoteState.noEvent) => 'No event came from it.',
      GameVote(state: VoteState.tie) => 'It ended in a tie.',
      _ => 'It was still open, until ${_when(vote.endsAt)}.',
    };
    return Html.tag(Tag.div, [
      for (final game in vote.games) row(game.name, game.votes),
      for (final time in vote.times) row(_when(time.startsAt), time.votes),
      Html.tag(Tag.p, [
        _quiet(
          'A vote on a game night. '
          '${countText(vote.voters, 'person', 'people')} voted. $result',
        ),
      ], isTyped: true),
    ], className: 'box');
  }

  /// Without the times of each person. They are for planning, not for keeping.
  Html _freeTimes(FreeTimes times) => Html.tag(Tag.p, [
    _quiet(
      'A question of when people are free, ${daysText(times.days)}. '
      '${countText(times.answered, 'person', 'people')} answered.'
      '${times.event == null ? '' : ' An event was planned from it.'}',
    ),
  ]);

  /// Without what each person plays or who stands by.
  Html _players(PlayerAsk ask) => Html.tag(Tag.p, [
    _quiet(
      'A question of who is up for a game. ${ask.people.length} of '
      '${ask.places} were in.',
    ),
  ]);

  /// Its files stand below it, like those of any message.
  Html _form(Message message, FilledForm form) => Html.tag(Tag.div, [
    Html.tag(Tag.p, [_quiet(form.name)], isTyped: true),
    for (final answer in form.answers) ...[
      Html.tag(Tag.p, [_quiet(answer.name)], isTyped: true),
      if (answer.kind?.isWritten ?? false)
        for (final block in parseMessage(answer.text)) _block(block)
      else
        Html.tag(Tag.p, [
          _text(
            answer.kind == FieldKind.file
                ? message.files
                          .where((file) => file.id == answer.value)
                          .firstOrNull
                          ?.name ??
                      'The file is gone'
                : answer.text,
          ),
        ], isTyped: true),
    ],
  ], className: 'box');

  Html _block(MessageBlock block) => switch (block) {
    ParagraphBlock(:final runs) => Html.tag(Tag.p, _runs(runs), isTyped: true),
    CodeBlock(:final code) => Html.tag(Tag.pre, [
      Html.tag(Tag.code, [_text(code)]),
    ]),
    QuoteBlock(:final blocks) => Html.tag(Tag.blockquote, [
      for (final one in blocks) _block(one),
    ]),
    ListBlock(:final items) => Html.tag(
      items.first.number == null ? Tag.ul : Tag.ol,
      [
        for (final item in items)
          Html.tag(Tag.li, [
            for (final one in item.blocks) _block(one),
          ], value: _numberOf(item)),
      ],
    ),
  };

  static int? _numberOf(ListItem item) =>
      int.tryParse((item.number ?? '').replaceAll(RegExp(r'\D'), ''));

  List<Html> _runs(List<TextRun> runs) {
    final parts = <Html>[];
    for (var at = 0; at < runs.length;) {
      final link = runs[at].link;
      if (link == null) {
        parts.add(_run(runs[at++]));
        continue;
      }
      final text = <Html>[];
      while (at < runs.length && identical(runs[at].link, link)) {
        text.add(_run(runs[at++]));
      }
      parts.add(Html.link(link.uri, text));
      if (!link.showsAddress) parts.add(_quiet(' (${link.uri})'));
    }
    return parts;
  }

  Html _run(TextRun run) {
    var part = run.mention
        ? Html.tag(Tag.strong, [_text('@${content.nameOf(run.text)}')])
        : _text(run.text);
    if (run.code) part = Html.tag(Tag.code, [part]);
    if (run.italic) part = Html.tag(Tag.em, [part]);
    if (run.bold) part = Html.tag(Tag.strong, [part]);
    return part;
  }

  Html _file(SharedFile file) {
    final size = sizeText(file.size);
    Html line(String text) => Html.tag(Tag.p, [_quiet(text)]);
    switch (content.files[file.id]) {
      case SavedFile(:final folder, :final name, :final kind):
        final address = localAddress(folder, name);
        final facts = kind.facts;
        final link = Html.local(address, [_text(name)]);
        return Html.tag(Tag.div, [
          if (kind.show == Show.picture && facts != null) ...[
            if (isSafeToDecode(facts))
              Html.picture(
                address,
                name: file.name,
                width: facts.width,
                height: facts.height,
              ),
          ] else if (kind.show == Show.sound || kind.show == Show.video)
            Html.player(address, isVideo: kind.show == Show.video),
          if (kind.show == Show.picture &&
              facts != null &&
              isSafeToDecode(facts))
            line('$name, $size')
          else
            Html.tag(Tag.p, [link, _quiet(', $size')]),
        ]);
      case MissingFile(why: WhyMissing.tooLarge):
        return line(
          '${file.name}, $size. Left out, because it is larger than '
          '${sizeText(content.largest ?? 0)}.',
        );
      case MissingFile(why: WhyMissing.cleared):
        return line(
          '${file.name}, $size. Not here, because it was cleared to save space.',
        );
      case MissingFile(why: WhyMissing.gone):
        return line('${file.name}, $size. Not here, because it was deleted.');
      case MissingFile(why: WhyMissing.unreadable):
        return line(
          '${file.name}, $size. Not here, because it could not be read.',
        );
      case null:
        return line(
          '${file.name}, $size. Not here, because the copy was stopped before.',
        );
    }
  }

  /// Leads to [message] in its month.
  Html _place(Message message) {
    final root = _byId[message.threadRootId] ?? message;
    return Html.local(_pageOf(root.createdAt), [
      _text(_when(message.createdAt)),
    ], part: 'm${message.seq}');
  }

  Html _listed(SharedFile file, Message message) => Html.tag(Tag.div, [
    _file(file),
    Html.tag(Tag.p, [_quiet('${message.authorName}, '), _place(message)]),
  ], className: 'message');

  Html _thread(Message root) => _row(
    Html.local(_pageOf(root.createdAt), [
      _text(_firstLine(root)),
    ], part: 't${root.seq}'),
    '${root.authorName}, ${dayInWords(root.createdAt, withYear: true)}, '
    '${countText(_repliesTo(root).length, 'answer')}',
  );

  static String _firstLine(Message message) {
    if (message.isDeleted) return 'A deleted message';
    if (message.isStream) {
      return '${message.isVideo ? 'Video' : 'Stream'}: ${streamTitle(message)}';
    }
    if (message.kind == MessageKind.celebration) return _celebrated;
    final line = message.words
        .split('\n')
        .firstWhere((one) => one.trim().isNotEmpty, orElse: () => 'A file');
    return line.runes.length <= 120
        ? line
        : '${String.fromCharCodes(line.runes.take(120))}…';
  }

  List<Html> _pins() => [
    for (final pin in _pinned)
      Html.tag(Tag.div, [
        _head(pin.message, _when(pin.message.createdAt)),
        ..._body(pin.message),
        Html.tag(Tag.p, [
          _quiet('Pinned by ${pin.byName}, '),
          _place(pin.message),
        ]),
      ], className: 'message'),
  ];

  List<Html> _decisions() {
    final titles = {
      for (final (:decision, :title) in _decided) decision.id: title,
    };
    return [
      for (final (:decision, :title) in _decided)
        Html.tag(Tag.div, [
          Html.tag(Tag.p, [
            Html.tag(Tag.strong, [_text(title)]),
          ], isTyped: true),
          if (decision.mark.replacedBy case final newer?)
            Html.tag(Tag.p, [
              _text(
                'This was replaced later'
                '${switch (titles[newer]) {
                  null => '.',
                  final now => ' by: $now',
                }}',
              ),
            ], isTyped: true),
          Html.tag(Tag.p, [
            _quiet(
              '${decision.mark.markedByName} marked it on '
              '${dayInWords(decision.markedAt, withYear: true)}. ',
            ),
            if (decision.message case final message?) ...[
              _quiet('${message.authorName}, '),
              _place(message),
            ] else
              _quiet('The message was deleted.'),
          ]),
        ], className: 'message'),
    ];
  }
}
