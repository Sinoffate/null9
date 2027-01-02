import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_list.dart' show filesText, sizeText;
import '../health/machine_space.dart' show SizeBars;
import '../message_body/markup.dart' show withoutHiddenControls;
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'ranks.dart';
import 'parts.dart';

/// What the bars stand for.
enum _By {
  channel('Channel'),
  person('Person'),
  kind('Kind');

  const _By(this.label);
  final String label;
}

/// The sizes to look for, in megabytes, and the ages in days.
const _sizes = [1, 5, 10, 20, 50, 100];
const _ages = {
  30: '1 month',
  90: '3 months',
  180: '6 months',
  365: '1 year',
  730: '2 years',
};

String _day(DateTime time) => dayInWords(time.toLocal(), withYear: true);

/// What takes up space in the channels where the person may delete messages, and clearing old
/// large files there.
class SpacePage extends StatefulWidget {
  const SpacePage({super.key, required this.session});

  final Session session;

  @override
  State<SpacePage> createState() => _SpacePageState();
}

class _SpacePageState extends State<SpacePage> {
  ServerSpace? _space;
  bool _hasFailed = false;
  _By _by = _By.channel;

  int _larger = 20;
  int _older = 365;
  String? _channelId;

  /// Null while it loads.
  List<OldFile>? _files;
  bool _hasMore = false;
  Set<String> _ticked = {};

  /// What the last clearing did.
  (String, String?)? _done;
  final _doneFocus = FocusNode();
  bool _isBusy = false;

  /// Counts what was asked for, so that a slow answer can't replace a newer one.
  int _asked = 0;

  /// The same for the sums, which don't depend on what is looked for.
  int _counted = 0;
  Timer? _telling;

  Session get _session => widget.session;
  Null9Api get _api => _session.api;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _telling?.cancel();
    _doneFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final asked = ++_asked;
    final counted = ++_counted;
    setState(() => _hasFailed = false);
    try {
      final (space, (files, hasMore)) = await (
        _api.space(_session.serverId!),
        _oldFiles(),
      ).wait;
      if (!mounted) return;
      setState(() {
        if (counted == _counted) _space = space;
        if (asked == _asked) _showFiles(files, hasMore);
      });
    } on ParallelWaitError {
      if (mounted && asked == _asked) setState(() => _hasFailed = true);
    }
  }

  Future<(List<OldFile>, bool)> _oldFiles() => _api.oldFiles(
    _session.serverId!,
    largerThan: _larger * 1000 * 1000,
    olderThan: _older,
    channelId: _channelId,
  );

  void _showFiles(List<OldFile> files, bool hasMore) {
    _files = files;
    _hasMore = hasMore;
    _ticked = {
      for (final file in files)
        if (!file.isPinned) file.id,
    };
  }

  /// Looks for other files, after [change] to what is looked for.
  Future<void> _look(VoidCallback change) async {
    final asked = ++_asked;
    setState(() {
      change();
      _files = null;
      _done = null;
    });
    try {
      final (files, hasMore) = await _oldFiles();
      if (!mounted || asked != _asked) return;
      setState(() => _showFiles(files, hasMore));
    } on ApiException {
      if (mounted && asked == _asked) setState(() => _hasFailed = true);
    }
  }

  void _tick(OldFile file, {required bool isTicked}) {
    setState(() => isTicked ? _ticked.add(file.id) : _ticked.remove(file.id));
    // Once, after the last change.
    _telling?.cancel();
    _telling = Timer(const Duration(seconds: 1), () {
      if (!mounted) return;
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          _sum(),
          Directionality.of(context),
        ),
      );
    });
  }

  List<OldFile> get _chosen => [
    for (final file in _files ?? const <OldFile>[])
      if (_ticked.contains(file.id)) file,
  ];

  int get _chosenSize => _chosen.fold(0, (all, file) => all + file.size);

  String _sum() {
    final files = _files!;
    final pinned = files.where((f) => f.isPinned && !_ticked.contains(f.id));
    return [
      if (_chosen.isEmpty)
        'Nothing is ticked'
      else
        '${_chosen.length} of ${filesText(files.length)}, ${sizeText(_chosenSize)}',
      if (pinned.length == 1) 'The pinned one stays',
      if (pinned.length > 1) 'The ${pinned.length} pinned ones stay',
      if (_hasMore) 'There are more. Clear these first',
    ].join('. ');
  }

  Future<void> _clear() async {
    final chosen = _chosen;
    final size = sizeText(_chosenSize);
    final count = filesText(chosen.length);
    final isOne = chosen.length == 1;
    final last = _day(DateTime.now().add(const Duration(days: 7)));
    FilesTotal? cleared;
    final isDone = await askFirst(
      context,
      _session,
      title: 'Clear $count, $size?',
      text:
          '${isOne ? 'The message stays and says that its file was' : 'The messages stay and say that their files were'} '
          'cleared. You can bring ${isOne ? 'the file' : 'the files'} back until $last, and until then '
          'the space is not free yet. After that '
          '${isOne ? 'it is' : 'they are'} gone for good.\n\n'
          'The log shows that you cleared $count, without '
          '${isOne ? 'its name' : 'their names'}.',
      action: 'Clear $count',
      onAction: () async => cleared = await _api.clearFiles(
        _session.serverId!,
        [for (final file in chosen) file.id],
        pinnedIds: [
          for (final file in chosen)
            if (file.isPinned) file.id,
        ],
      ),
    );
    if (!isDone || !mounted) return;
    final files = cleared!.files;
    final missed = chosen.length - files;
    setState(
      () => _done = (
        files == 1 ? '1 file was cleared' : '${filesText(files)} were cleared',
        switch (missed) {
          0 => null,
          1 =>
            'One had been deleted, pinned, cleared or put on the photo wall '
                'meanwhile.',
          _ =>
            '$missed had been deleted, pinned, cleared or put on the photo '
                'wall meanwhile.',
        },
      ),
    );
    await _load();
    if (mounted) _doneFocus.requestFocus();
  }

  Future<void> _bringBack(Clearing clearing) async {
    setState(() => _isBusy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final back = await _api.bringBack(_session.serverId!, clearing.id);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            back.files == 1
                ? '1 file is back'
                : '${filesText(back.files)} are back',
          ),
        ),
      );
    } on ApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _done = null;
    });
    await _load();
  }

  Widget _failed() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 12,
    children: [
      const Problem('The files could not be counted. Check your connection.'),
      OutlinedButton(
        onPressed: () => unawaited(_load()),
        child: const Text('Try again'),
      ),
    ],
  );

  Widget _oldList(BuildContext context, List<OldFile> files) {
    final palette = context.palette;
    if (files.isEmpty) {
      return const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Nothing this large and old',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          Muted(
            'Try smaller or newer files. Pictures on the photo wall stay, so they '
            'are not listed. Nor are files of people who don\'t rank below you.',
          ),
        ],
      );
    }
    final chosen = _chosen.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final file in files)
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.line)),
            ),
            child: CheckboxListTile(
              key: ValueKey(file.id),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _ticked.contains(file.id),
              onChanged: (value) => _tick(file, isTicked: value ?? false),
              title: Text(
                withoutHiddenControls(file.name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                [
                  if (file.isPinned) 'Pinned',
                  _session.channelOf(file.channelId)?.name ??
                      'A channel you can\'t see now',
                  '${file.authorName}, ${_day(file.sentAt)}',
                ].join('. '),
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
              secondary: Text(
                sizeText(file.size),
                style: const TextStyle(fontSize: 16),
              ),
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 12,
          children: [
            Muted(_sum()),
            FilledButton(
              onPressed: chosen == 0 ? null : () => unawaited(_clear()),
              child: Text(
                chosen == 0 ? 'Clear files…' : 'Clear ${filesText(chosen)}…',
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _filters(BuildContext context) {
    final channels = [
      for (final channel in _session.server?.channels ?? const <Channel>[])
        if (channel.permissions.contains('manage_messages')) channel,
    ];
    final fields = [
      _Choice(
        label: 'Larger than',
        value: _larger,
        choices: {for (final size in _sizes) size: '$size MB'},
        onChosen: (size) => unawaited(_look(() => _larger = size!)),
      ),
      _Choice(
        label: 'Older than',
        value: _older,
        choices: _ages,
        onChosen: (days) => unawaited(_look(() => _older = days!)),
      ),
      _Choice<String?>(
        label: 'In',
        // It can be deleted meanwhile.
        value: channels.any((c) => c.id == _channelId) ? _channelId : null,
        choices: {
          null: 'All channels',
          for (final channel in channels) channel.id: channel.name,
        },
        onChosen: (id) => unawaited(_look(() => _channelId = id)),
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth < 560
          ? Column(spacing: 12, children: fields)
          : Row(
              spacing: 12,
              children: [for (final field in fields) Expanded(child: field)],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final space = _space;
    if (_hasFailed) return _failed();
    if (space == null) {
      return const Align(
        alignment: Alignment.topLeft,
        child: CircularProgressIndicator(semanticsLabel: 'Counting the files'),
      );
    }
    final bars = switch (_by) {
      _By.channel => [
        for (final (id, total) in space.channels)
          (_session.channelOf(id)?.name ?? 'Another channel', total.size),
      ],
      _By.person => [
        for (final (name, total) in space.people) (name, total.size),
      ],
      _By.kind => [
        for (final (kind, total) in space.kinds)
          (
            switch (kind) {
              SharedKind.pictures => 'Pictures',
              SharedKind.voiceMessages => 'Voice messages',
              _ => 'Other files',
            },
            total.size,
          ),
      ],
    };
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(sizeText(space.total.size), style: palette.heading(26)),
                Muted(
                  'in ${filesText(space.total.files)}, in the channels where '
                  'you may delete messages',
                  size: 16,
                ),
              ],
            ),
            if (space.total.files > 0) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final by in _By.values)
                    ChoiceChip(
                      label: Text(by.label),
                      selected: _by == by,
                      onSelected: (_) => setState(() => _by = by),
                    ),
                ],
              ),
              SizeBars(bars),
            ],
            const Divider(height: 1),
            const SectionTitle('Clear old large files'),
            if (_done case (final what, final missed))
              Focus(
                focusNode: _doneFocus,
                child: Semantics(
                  container: true,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: palette.panel,
                      borderRadius: palette.corners,
                    ),
                    child: Row(
                      spacing: 12,
                      children: [
                        ExcludeSemantics(
                          child: Icon(Icons.check, color: palette.muted),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                what,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              if (missed != null) Muted(missed),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            _filters(context),
            if (_files case final files?)
              _oldList(context, files)
            else
              const Align(
                alignment: Alignment.topLeft,
                child: CircularProgressIndicator(
                  semanticsLabel: 'Looking for files',
                ),
              ),
            if (space.cleared.isNotEmpty) ...[
              const Divider(height: 1),
              const SectionTitle('Cleared lately'),
              for (final clearing in space.cleared)
                Row(
                  spacing: 12,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${filesText(clearing.total.files)}, '
                            '${sizeText(clearing.total.size)}',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Muted(
                            'By ${clearing.byId == _session.account.id ? 'you' : clearing.byName}, '
                            '${_day(clearing.at)}. Gone for good on '
                            '${_day(clearing.until)}',
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _isBusy
                          ? null
                          : () => unawaited(_bringBack(clearing)),
                      icon: const Icon(Icons.undo),
                      label: const Text('Bring back'),
                    ),
                  ],
                ),
              const Muted(
                'They take up space until then. What nobody brings back goes '
                'by itself.',
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Choice<T> extends StatelessWidget {
  const _Choice({
    super.key,
    required this.label,
    required this.value,
    required this.choices,
    required this.onChosen,
  });

  final String label;
  final T value;
  final Map<T, String> choices;
  final ValueChanged<T?> onChosen;

  @override
  Widget build(BuildContext context) => InputDecorator(
    decoration: InputDecoration(labelText: label),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<T>(
        value: value,
        isExpanded: true,
        isDense: true,
        items: [
          for (final MapEntry(:key, :value) in choices.entries)
            DropdownMenuItem(
              value: key,
              child: Text(value, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: onChosen,
      ),
    ),
  );
}
