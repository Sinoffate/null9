import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_list.dart' show sizeText;
import '../permissions/parts.dart' show Muted, askFirst, problemText;
import '../random_id.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'channel_copies.dart';
import 'copied_files.dart' show folderName;
import 'pages.dart' show countText, numberText;

/// Lets everything below it save copies of channels. With [copies] of null, nobody may
/// notice that it can be done.
class ChannelCopiesScope extends InheritedWidget {
  const ChannelCopiesScope({
    super.key,
    required this.copies,
    required super.child,
  });

  final ChannelCopies? copies;

  /// Null where nobody can save copies.
  static ChannelCopies? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChannelCopiesScope>()?.copies;

  @override
  bool updateShouldNotify(ChannelCopiesScope old) => old.copies != copies;
}

/// What saves copies of [channel], if this person may do that here.
ChannelCopies? copiesFor(
  BuildContext context,
  Session session,
  Channel channel,
) =>
    (session.server?.hasCopies ?? false) &&
        channel.kind == ChannelKind.text &&
        channel.may('save_copies')
    ? ChannelCopiesScope.of(context)
    : null;

/// How far a [copy] is, in a few words.
String copyInWords(ChannelCopy copy) => switch (copy.stage) {
  CopyStage.saving => 'Saving, ${copy.percent}%',
  CopyStage.waiting => 'Waiting, ${copy.percent}%',
  CopyStage.stopped => 'Stopped at ${copy.percent}%',
  CopyStage.ready => 'The copy is ready',
  CopyStage.shut => "You can't read ${copy.channelName} any more",
};

/// Begins a copy of [channel], or shows the one that there is.
Future<void> showSaveCopy(
  BuildContext context,
  Session session,
  ChannelCopies copies,
  Channel channel,
) async {
  copies.shown.add(channel.id);
  await showDialog<void>(
    context: context,
    builder: (_) =>
        _SaveCopy(session: session, copies: copies, channel: channel),
  );
  copies.shown.remove(channel.id);
  // The person has seen how it ended.
  if (copies.of(channel.id) case final copy? when copy.hasEnded) {
    copies.forget(copy);
  }
}

/// Deletes a [copy] once the person has said so again. It can't be brought back.
Future<bool> _throwAway(
  BuildContext context,
  Session session,
  ChannelCopy copy,
) => askFirst(
  context,
  session,
  title: 'Throw this copy away?',
  text:
      'What was saved in the folder "${p.basename(copy.folder)}" is deleted. The '
      'channel was told of the copy, and that stays.',
  action: 'Throw away',
  onAction: copy.throwAway,
);

/// The row in the settings of a channel.
class SaveCopyRow extends StatefulWidget {
  const SaveCopyRow({
    super.key,
    required this.session,
    required this.copies,
    required this.channel,
  });

  final Session session;
  final ChannelCopies copies;
  final Channel channel;

  @override
  State<SaveCopyRow> createState() => _SaveCopyRowState();
}

class _SaveCopyRowState extends State<SaveCopyRow> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.copies.look(widget.channel.id));
  }

  void _show() => unawaited(
    showSaveCopy(context, widget.session, widget.copies, widget.channel),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.copies,
    builder: (context, _) {
      final copy = widget.copies.of(widget.channel.id);
      return Wrap(
        spacing: 12,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Save a copy', style: TextStyle(fontSize: 15)),
              Muted(
                copy == null
                    ? 'Pages for any browser, on this device'
                    : copyInWords(copy),
              ),
              if (copy != null &&
                  copy.stage == CopyStage.stopped &&
                  !copy.mayGoOn)
                const Muted('It is too old to go on.'),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (copy == null)
                OutlinedButton(
                  onPressed: _show,
                  child: const Text('Save a copy…'),
                )
              else if (copy.stage == CopyStage.stopped) ...[
                if (copy.mayGoOn)
                  FilledButton(
                    onPressed: copy.goOn,
                    child: const Text('Go on'),
                  ),
                OutlinedButton(
                  onPressed: () =>
                      unawaited(_throwAway(context, widget.session, copy)),
                  child: const Text('Throw away'),
                ),
              ] else
                OutlinedButton(onPressed: _show, child: const Text('Show')),
            ],
          ),
        ],
      );
    },
  );
}

class _SaveCopy extends StatelessWidget {
  const _SaveCopy({
    required this.session,
    required this.copies,
    required this.channel,
  });

  final Session session;
  final ChannelCopies copies;
  final Channel channel;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: copies,
    builder: (context, _) => switch (copies.of(channel.id)) {
      null => _Choices(session: session, copies: copies, channel: channel),
      final copy when copy.hasEnded => _Ended(
        session: session,
        copies: copies,
        copy: copy,
      ),
      final copy => _Running(session: session, copy: copy),
    },
  );
}

Widget _window(String title, List<Widget> children, List<Widget> actions) =>
    AlertDialog(
      title: Text(title),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: children,
        ),
      ),
      actions: actions,
    );

enum _From { everything, lastYear, days }

/// Everything to choose before the channel is told.
class _Choices extends StatefulWidget {
  const _Choices({
    required this.session,
    required this.copies,
    required this.channel,
  });

  final Session session;
  final ChannelCopies copies;
  final Channel channel;

  @override
  State<_Choices> createState() => _ChoicesState();
}

class _ChoicesState extends State<_Choices> {
  static const _limits = <int?>[null, 1000000000, 100000000, 10000000, 0];

  /// So that asking again after a lost answer does not tell the channel twice.
  final _nonce = randomId();
  final _today = DateTime.now();
  _From _from = _From.everything;
  DateTimeRange? _days;
  int? _largest = 100000000;
  String? _parent;
  CopySize? _size;
  String? _sizeProblem;
  int _asked = 0;
  bool _isBusy = false;

  /// What went wrong after the last press.
  ({String title, String text, bool mayTryAgain})? _problem;

  Channel get _channel => widget.channel;

  @override
  void initState() {
    super.initState();
    unawaited(_measure());
    unawaited(
      widget.copies.places.usualFolder().then((folder) {
        if (mounted) setState(() => _parent ??= folder);
      }),
    );
  }

  DateTime? get _since => switch (_from) {
    _From.everything => null,
    _From.lastYear => DateTime(_today.year - 1, _today.month, _today.day),
    _From.days => _days!.start,
  };

  /// The day after the last one.
  DateTime? get _until => switch (_from) {
    _From.days => DateTime(
      _days!.end.year,
      _days!.end.month,
      _days!.end.day + 1,
    ),
    _ => null,
  };

  Future<void> _measure() async {
    final asked = ++_asked;
    setState(() {
      _size = null;
      _sizeProblem = null;
      _problem = null;
    });
    CopySize? size;
    String? problem;
    try {
      size = await widget.session.api.copySize(
        _channel.id,
        since: _since,
        until: _until,
        largest: _largest,
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      problem = problemText(widget.session, error);
    }
    if (!mounted || asked != _asked) return;
    setState(() {
      _size = size;
      _sizeProblem = problem;
    });
  }

  Future<void> _choose(_From from) async {
    if (from == _From.days) {
      final days = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: _today,
        initialDateRange: _days,
        // The one with a calendar takes the whole window, and covers the call.
        initialEntryMode: DatePickerEntryMode.inputOnly,
      );
      if (days == null || !mounted) return;
      _days = days;
    }
    _from = from;
    await _measure();
  }

  void _limit(int? largest) {
    _largest = largest;
    unawaited(_measure());
  }

  Future<void> _pick() async {
    final folder = await widget.copies.places.pickFolder();
    if (folder == null || !mounted) return;
    setState(() {
      _parent = folder;
      _problem = null;
    });
  }

  Future<void> _save() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final server = widget.session.server!;
    try {
      await widget.copies.begin(
        _channel,
        server: (id: server.id, name: server.name),
        size: _size!,
        largest: _largest,
        hasEnd: _until != null,
        parent: _parent!,
        nonce: _nonce,
      );
    } on ApiException catch (error) {
      _problem = (
        title: 'Nothing was saved.',
        text: error.isPassing
            ? 'The channel could not be told. Check your connection.'
            : 'The channel could not be told. ${error.message}',
        mayTryAgain: true,
      );
    } on FileSystemException {
      _problem = (
        title: "That folder can't be used.",
        text: 'Choose another one.',
        mayTryAgain: false,
      );
    }
    if (mounted) setState(() => _isBusy = false);
  }

  String _limitText(int? limit) => switch (limit) {
    null => 'Leave out none',
    0 => 'Leave out all files',
    _ => sizeText(limit),
  };

  Widget _sizeRow() {
    final size = _size;
    if (_sizeProblem case final problem?) {
      return Note(
        text: problem,
        action: OutlinedButton(
          onPressed: () => unawaited(_measure()),
          child: const Text('Try again'),
        ),
      );
    }
    if (size == null) return const Muted('Counting…', size: 16);
    if (size.messages == 0) {
      return const Note(
        title: 'No messages from then.',
        text: 'Choose other days.',
        icon: Icons.chat_bubble_outline,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${countText(size.messages, 'message')}, '
          '${countText(size.pictures, 'picture')}',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        Muted(
          '${size.others == 0 ? '' : 'and ${countText(size.others, 'other file')}. '}'
          'About ${sizeText(size.estimate)}',
          size: 15,
        ),
      ],
    );
  }

  Widget _fromButton(_From from, String text) {
    final isChosen = _from == from;
    return Semantics(
      selected: isChosen,
      inMutuallyExclusiveGroup: true,
      child: OutlinedButton.icon(
        style: isChosen
            ? OutlinedButton.styleFrom(
                side: BorderSide(color: context.palette.accent, width: 2),
              )
            : null,
        onPressed: _isBusy ? null : () => unawaited(_choose(from)),
        icon: isChosen ? const Icon(Icons.check, size: 18) : null,
        label: Text(text),
      ),
    );
  }

  Widget _promise(IconData icon, String text) => Row(
    spacing: 12,
    children: [
      Icon(icon, size: 18, color: context.palette.muted),
      Expanded(child: Muted(text, size: 15)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final size = _size;
    final parent = _parent;
    final free = parent == null ? null : widget.copies.places.freeSpace(parent);
    final hasMessages = size != null && size.messages > 0;
    final isFull = hasMessages && free != null && free < size.estimate;
    final days = _days;
    return _window(
      'Save a copy of ${_channel.name}',
      [
        _sizeRow(),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            const Text('From when', style: TextStyle(fontSize: 15)),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _fromButton(_From.everything, 'Everything'),
                _fromButton(_From.lastYear, 'The last year'),
                _fromButton(
                  _From.days,
                  _from == _From.days && days != null
                      ? '${dayInWords(days.start, withYear: true)} to '
                            '${dayInWords(days.end, withYear: true)}'
                      : 'From a day to a day…',
                ),
              ],
            ),
          ],
        ),
        DropdownButtonFormField<int?>(
          // Another button can change it too.
          key: ValueKey(_largest),
          initialValue: _largest,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Leave out files larger than',
          ),
          selectedItemBuilder: (_) => [
            for (final limit in _limits)
              Text(
                '${_limitText(limit)}'
                '${size == null || size.leftOut == 0 ? '' : '. Leaves out ${countText(size.leftOut, 'file')}, ${sizeText(size.leftOutBytes)}'}',
                overflow: TextOverflow.ellipsis,
              ),
          ],
          items: [
            for (final limit in _limits)
              DropdownMenuItem(value: limit, child: Text(_limitText(limit))),
          ],
          onChanged: _isBusy ? null : _limit,
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            const Text('Where', style: TextStyle(fontSize: 15)),
            Row(
              spacing: 12,
              children: [
                Expanded(
                  child: Text(
                    parent == null
                        ? 'Choose a folder'
                        : '${p.basename(parent)} / '
                              '${folderName(_channel.name, _today)}',
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
                OutlinedButton(
                  onPressed: _isBusy ? null : () => unawaited(_pick()),
                  child: const Text('Change'),
                ),
              ],
            ),
          ],
        ),
        if (isFull)
          Note(
            title: 'Not enough room there.',
            text:
                'It needs about ${sizeText(size.estimate)}, and '
                '${sizeText(free)} are free.',
            isBelow: true,
            action: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: () => unawaited(_pick()),
                  child: const Text('Choose another folder'),
                ),
                if (_largest != 0)
                  OutlinedButton(
                    onPressed: () => _limit(0),
                    child: const Text('Without files'),
                  ),
              ],
            ),
          ),
        Column(
          spacing: 8,
          children: [
            _promise(
              Icons.chat_bubble_outline,
              'The channel is told first: ${widget.session.account.displayName} '
              'saved a copy of this channel.',
            ),
            _promise(
              Icons.delete_outline,
              'What someone deletes later stays in your copy.',
            ),
            _promise(
              Icons.lock_open_outlined,
              'Anyone who can open the folder can read it. It is not locked.',
            ),
          ],
        ),
        if (_problem case final problem?)
          Note(
            title: problem.title,
            text: problem.text,
            isError: true,
            action: problem.mayTryAgain
                ? OutlinedButton(
                    onPressed: () => unawaited(_save()),
                    child: const Text('Try again'),
                  )
                : null,
          ),
      ],
      [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _isBusy || !hasMessages || isFull || parent == null
              ? null
              : () => unawaited(_save()),
          child: const Text('Tell the channel and save'),
        ),
      ],
    );
  }
}

class _Running extends StatelessWidget {
  const _Running({required this.session, required this.copy});

  final Session session;
  final ChannelCopy copy;

  @override
  Widget build(BuildContext context) {
    final isStopped = copy.stage == CopyStage.stopped;
    final size = copy.size;
    String count(int done, int all, String one) =>
        '${numberText(done)} of ${countText(all, one)}';
    return _window(
      'Save a copy of ${copy.channelName}',
      [
        Row(
          children: [
            Expanded(
              child: Text(
                copyInWords(copy),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (copy.minutesLeft case final minutes?)
              Muted('About ${countText(minutes, 'minute')}', size: 15),
          ],
        ),
        // Says it at each quarter, not at each percent.
        Semantics(
          liveRegion: true,
          label: '${copy.percent ~/ 25 * 25}% saved',
          child: ExcludeSemantics(
            child: LinearProgressIndicator(
              value: copy.percent / 100,
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ),
        Muted(
          [
            count(copy.messagesDone, size.messages, 'message'),
            if (size.pictures > 0)
              count(copy.picturesDone, size.pictures, 'picture'),
            if (size.others > 0)
              count(copy.othersDone, size.others, 'other file'),
          ].join(', '),
          size: 15,
        ),
        if (copy.stage == CopyStage.waiting)
          const Note(
            icon: Icons.info_outline,
            text: 'Null9 has lost the connection. It goes on from here by itself.',
          )
        else if (isStopped)
          if (copy.problem case final problem?)
            Note(text: problem, isError: true)
          else
            const SizedBox.shrink()
        else
          const Muted(
            'It goes on while Null9 is open, also when you close this window. You '
            'find it again in the settings of the channel.',
            size: 15,
          ),
      ],
      [
        if (isStopped) ...[
          TextButton(
            onPressed: () => unawaited(_throwAway(context, session, copy)),
            child: const Text('Throw away'),
          ),
          if (copy.mayGoOn)
            FilledButton(onPressed: copy.goOn, child: const Text('Go on')),
        ] else ...[
          OutlinedButton(
            onPressed: () {
              unawaited(copy.stop());
              Navigator.pop(context);
            },
            child: const Text('Stop'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close the window'),
          ),
        ],
      ],
    );
  }
}

class _Ended extends StatelessWidget {
  const _Ended({
    required this.session,
    required this.copies,
    required this.copy,
  });

  final Session session;
  final ChannelCopies copies;
  final ChannelCopy copy;

  Future<void> _throwAwayAndClose(BuildContext context) async {
    // This window shows something else once there is no copy.
    final navigator = Navigator.of(context);
    if (await _throwAway(context, session, copy)) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final open = FilledButton.icon(
      onPressed: () => unawaited(copies.places.openFolder(copy.folder)),
      icon: const Icon(Icons.folder_open_outlined),
      label: const Text('Open the folder'),
    );
    final missing = copy.missing;
    Text says(String text) => Text(text, style: const TextStyle(fontSize: 16));
    if (copy.stage == CopyStage.shut) {
      return _window(
        copyInWords(copy),
        [says('What was saved until then is in the folder.')],
        [
          TextButton(
            onPressed: () => unawaited(_throwAwayAndClose(context)),
            child: const Text('Throw it away'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Keep it'),
          ),
        ],
      );
    }
    return _window(
      missing == 0
          ? 'The copy is ready'
          : 'The copy is ready, without ${countText(missing, 'file')}',
      [
        if (missing > 0)
          says(
            missing == 1
                ? "It was deleted while the copy was saving, or couldn't be read."
                : "They were deleted while the copy was saving, or couldn't be "
                      'read.',
          ),
        says(
          '${countText(copy.messagesDone, 'message')} and '
          '${countText(copy.picturesDone, 'picture')}, ${sizeText(copy.bytes)}.'
          '${switch (copy.leftOut) {
            0 => '',
            1 => ' 1 larger file was left out.',
            final count => ' ${countText(count, 'larger file')} were left out.',
          }}',
        ),
      ],
      [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        open,
      ],
    );
  }
}
