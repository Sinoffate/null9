import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/message_tile.dart' show timeOf;
import '../screens/page_header.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'stream_log.dart';
import 'stream_summary.dart';
import 'summary_words.dart';

/// How one stream of this person went, and below it the others that this device knows.
class SummaryPage extends StatelessWidget {
  const SummaryPage({
    super.key,
    required this.session,
    required this.log,
    required this.summary,
    required this.onOpen,
    required this.onBack,
    required this.onClose,
  });

  final Session session;
  final StreamLog log;
  final StreamSummary summary;

  /// Shows another one in place of this.
  final ValueChanged<StreamSummary> onOpen;
  final VoidCallback onBack;

  /// Null on a phone.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PageHeader(
        title: 'How your stream went',
        detail: '',
        onBack: onBack,
        actions: [
          IconButton(
            tooltip: 'Delete this',
            onPressed: () => _delete(context, summary),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
        onClose: onClose,
        closeTooltip: 'Close streams',
      ),
      Expanded(
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 748),
            child: LayoutBuilder(
              builder: (context, box) => ListView(
                padding: context.palette.page(),
                children: _parts(context, isNarrow: box.maxWidth < 560),
              ),
            ),
          ),
        ),
      ),
    ],
  );

  void _delete(BuildContext context, StreamSummary one) =>
      _tell(context, '${_titleOf(context, one)} is deleted.', log.delete(one));

  void _deleteAll(BuildContext context) => _tell(
    context,
    'Your ${log.summaries.length} streams are deleted.',
    log.deleteAll(),
  );

  void _tell(BuildContext context, String what, VoidCallback undo) =>
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text('$what It was only on this device.'),
            duration: const Duration(seconds: 10),
            persist: false,
            action: SnackBarAction(label: 'Undo', onPressed: undo),
          ),
        );

  String _titleOf(BuildContext context, StreamSummary one) =>
      switch (one.title) {
        final title? => StreamerScope.safeText(context, title),
        null =>
          one.noPicture == NoPicture.obs
              ? 'Your stream from OBS'
              : 'Your stream',
      };

  List<Widget> _parts(BuildContext context, {required bool isNarrow}) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 15, color: palette.muted);
    final channel = session.loadedChannel(summary.channelId ?? '');
    final times =
        '${timeOf(context, summary.startedAt)} to '
        '${timeOf(context, summary.endedAt)}';
    final others = [
      for (final one in log.summaries)
        if (one != summary) one,
    ];
    return [
      Text(_titleOf(context, summary), style: palette.heading(20)),
      const SizedBox(height: 2),
      Text(
        [
          if (channel != null) 'In ${channel.name}',
          dayInWords(summary.startedAt),
          if (isNarrow) times,
        ].join(', '),
        style: muted,
      ),
      const SizedBox(height: 18),
      _Numbers(summary, times: times, isNarrow: isNarrow),
      const SizedBox(height: 20),
      if (summary.picture != null || summary.noPicture != null) ...[
        _Picture(summary),
        const SizedBox(height: 20),
      ],
      _LeftOut(summary),
      if (others.isNotEmpty) ...[
        const SizedBox(height: 24),
        Row(
          spacing: 12,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  PageHeading(
                    summary == log.summaries.first
                        ? 'Your streams before that'
                        : 'Your other streams',
                    size: 16,
                  ),
                  Text(
                    'The last ten stay on this device until you delete them or '
                    'sign out.',
                    style: muted,
                  ),
                ],
              ),
            ),
            if (!isNarrow) _deleteAllButton(context),
          ],
        ),
        const SizedBox(height: 8),
        for (final one in others) _other(context, one),
        if (isNarrow) ...[
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: _deleteAllButton(context),
          ),
        ],
      ],
    ];
  }

  Widget _deleteAllButton(BuildContext context) => OutlinedButton.icon(
    onPressed: () => _deleteAll(context),
    icon: const Icon(Icons.delete_outline, size: 18),
    label: const Text('Delete all'),
  );

  Widget _other(BuildContext context, StreamSummary one) {
    final palette = context.palette;
    final title = _titleOf(context, one);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () => onOpen(one),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: palette.heading(16),
                          ),
                          Text(
                            '${dayInWords(one.startedAt)}, '
                            '${lengthInWords(one.length)}'
                            '${switch (one.picture) {
                              final picture? => '. ${smoothInWords(picture)}',
                              null => '',
                            }}',
                            style: TextStyle(
                              fontSize: 14,
                              color: palette.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Delete $title',
            onPressed: () => _delete(context, one),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
    );
  }
}

/// How long it was, and how many watched.
class _Numbers extends StatelessWidget {
  const _Numbers(this.summary, {required this.times, required this.isNarrow});

  final StreamSummary summary;
  final String times;
  final bool isNarrow;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final length = lengthInWords(summary.length);
    final numbers = [
      (
        isNarrow ? length.replaceAll(RegExp('minutes?'), 'min') : length,
        isNarrow ? 'long' : times,
      ),
      if (summary.allViewers == 0)
        ('0', 'watched')
      else ...[
        (
          '${summary.mostViewers}',
          isNarrow ? 'at once, at most' : 'watched at once, at most',
        ),
        ('${summary.allViewers}', isNarrow ? 'in all' : 'watched in all'),
      ],
    ];
    final tiles = [
      for (final (number, what) in numbers)
        MergeSemantics(
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: isNarrow ? 12 : 18,
              vertical: 12,
            ),
            decoration: BoxDecoration(
              color: palette.panel,
              borderRadius: palette.corners,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(number, style: palette.heading(isNarrow ? 18 : 24)),
                Text(
                  what,
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              ],
            ),
          ),
        ),
    ];
    if (isNarrow && hasLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: tiles,
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: isNarrow ? 8 : 12,
        children: [for (final tile in tiles) Expanded(child: tile)],
      ),
    );
  }
}

/// How smooth the picture was, or why Null9 doesn't know.
class _Picture extends StatelessWidget {
  const _Picture(this.summary);

  final StreamSummary summary;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    const text = TextStyle(fontSize: 16, height: 1.4);
    final muted = TextStyle(fontSize: 15, height: 1.4, color: palette.muted);
    final isPhone = defaultTargetPlatform == TargetPlatform.android;
    final picture = summary.picture;
    final (icon, colour, title, parts) = switch (picture) {
      null => (
        Icons.info_outline,
        palette.muted,
        summary.noPicture == NoPicture.obs
            ? 'Only the length and the viewers'
            : 'No numbers about the picture',
        [
          Text(whyNoPicture(summary.noPicture!), style: text),
          if (summary.noPicture == NoPicture.obs)
            Text(
              'Null9 counts only while it is open. Who watched while it was closed '
              'is missing here.',
              style: muted,
            ),
        ],
      ),
      PictureSummary(:final sent, :final times, :final moreTimes) => (
        times.isEmpty
            ? Icons.check_circle_outline
            : Icons.warning_amber_rounded,
        times.isEmpty ? palette.text : palette.warning,
        smoothInWords(picture),
        [
          for (final time in times)
            Text(
              roughTimeInWords(
                time,
                timeOf: (time) => timeOf(context, time),
                device: isPhone ? 'phone' : 'computer',
              ),
              style: text,
            ),
          if (moreTimes > 0)
            Text(
              moreTimes == 1
                  ? 'And one shorter moment.'
                  : 'And $moreTimes shorter moments.',
              style: muted,
            ),
          for (final help in whatHelps({
            for (final time in times) time.trouble,
          }, isPhone: isPhone))
            Text(help, style: muted),
          // Otherwise the two lengths would not fit together.
          if (summary.length - sent >= const Duration(minutes: 1))
            Text(
              'The picture goes out only while someone watches. That was '
              '${lengthInWords(sent)}.',
              style: muted,
            ),
        ],
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Row(
          spacing: 10,
          children: [
            Icon(icon, size: 22, color: colour),
            Expanded(child: PageHeading(title, size: 18)),
          ],
        ),
        ...parts,
      ],
    );
  }
}

/// What the numbers don't say. It is there every time.
class _LeftOut extends StatelessWidget {
  const _LeftOut(this.summary);

  final StreamSummary summary;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          const PageHeading('What this page leaves out', size: 16),
          for (final (icon, text) in [
            (
              Icons.people_outline,
              'Viewers are not listed here. These numbers were counted on this '
                  'device, and only you can see them.',
            ),
            if (summary.picture != null)
              (
                Icons.info_outline,
                'It tells only about the way from this device to the server. Null9 '
                    "can't know how the picture looked for each viewer.",
              ),
          ])
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                Icon(icon, size: 18, color: palette.muted),
                Expanded(
                  child: Text(
                    text,
                    style: const TextStyle(fontSize: 15, height: 1.4),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
