import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../ai/ai_health.dart';
import '../api/null9_api.dart';
import '../game_news/game_news.dart';
import '../game_news/news_host_card.dart';
import '../permissions/navigation.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'health_card.dart';
import 'health_chart.dart';
import 'health_text.dart';
import 'health_week.dart';
import 'machine_health.dart';
import 'machine_space.dart';

/// How the machine of a server does, for the people who run it. It looks again by itself.
class HealthPage extends StatefulWidget {
  const HealthPage({super.key, required this.session, this.showsWeek = false});

  final Session session;

  /// Whether to show only the last 7 days. They have a page of their own on a phone.
  final bool showsWeek;

  @override
  State<HealthPage> createState() => _HealthPageState();
}

class _HealthPageState extends State<HealthPage> {
  /// The server looks at its machine once a minute.
  static const _every = Duration(seconds: 30);

  /// It writes down a row for its history as often as this.
  static const _rowsEvery = Duration(minutes: 10);

  late final Timer _timer;
  bool _isLoading = false;
  bool _hasAnswer = false;

  /// Null from a server that is too old to say.
  MachineHealth? _health;
  List<HealthRow>? _rows;
  DateTime? _rowsAt;
  ApiException? _problem;

  /// It holds for the whole machine, so it is the same on every server.
  NewsGames? get _news => widget.session.gameNews.of(widget.session.serverId);

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_every, (_) {
      // Nobody sees it then.
      final isSeen = switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
        _ => false,
      };
      if (isSeen) unawaited(_load());
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_isLoading) return;
    _isLoading = true;
    final api = widget.session.api;
    try {
      final health = await api.machineHealth();
      final now = DateTime.now();
      final areOld = _rowsAt == null || now.difference(_rowsAt!) >= _rowsEvery;
      if (health != null && areOld) {
        _rows = await api.healthHistory();
        _rowsAt = now;
      }
      _health = health;
      _hasAnswer = true;
      _problem = null;
    } on ApiException catch (error) {
      _problem = error;
    } finally {
      _isLoading = false;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: _content(context),
      ),
    ),
  );

  List<Widget> _content(BuildContext context) {
    final problem = _problem;
    if (problem?.problem == ApiProblem.forbidden) {
      return const [
        Note(
          icon: Icons.lock_outline,
          title: 'This page is only for hosts.',
          text: "You can't host on this machine any more.",
        ),
      ];
    }
    if (!_hasAnswer && problem?.problem == ApiProblem.notReady) {
      return const [_FirstLook()];
    }
    final health = _health;
    return [
      if (problem != null)
        Note(
          text: problem.message,
          action: OutlinedButton(
            onPressed: _load,
            child: const Text('Try again'),
          ),
        ),
      if (health != null)
        ..._numbers(context, health, _rows ?? const [])
      else if (_hasAnswer)
        const Note(
          text:
              'This server is from before Null9 could tell how its machine does. '
              'Update it to see that here.',
        )
      else if (problem == null)
        const Text('Loading…'),
    ];
  }

  List<Widget> _numbers(
    BuildContext context,
    MachineHealth health,
    List<HealthRow> rows,
  ) {
    final week = HealthWeek(
      health: health,
      rows: rows,
      hasTitle: !widget.showsWeek,
    );
    if (widget.showsWeek) return [week];
    final isPhone = MediaQuery.sizeOf(context).width < 600;
    return [
      Align(
        alignment: Alignment.centerRight,
        child: Muted(_lookedAt(health.at)),
      ),
      for (final warning in health.warnings) _note(warning, health, rows),
      _grid(_cards(health)),
      if (widget.session.server?.hasClearing ?? false)
        MachineSpaceView(session: widget.session),
      AiHealth(session: widget.session),
      if (health.knowsBackups) ..._backups(context, health),
      if (_news case final news?) NewsHostCard(isOn: news.isOn),
      if (isPhone)
        OutlinedButton(
          onPressed: () =>
              ServerNavigation.of(context)(const HealthPlace(showsWeek: true)),
          child: const Text('The last 7 days'),
        )
      else
        week,
    ];
  }

  static String _lookedAt(DateTime at) {
    final minutes = DateTime.now().difference(at).inMinutes;
    return minutes < 2 ? 'Looked just now' : 'Looked $minutes minutes ago';
  }

  Widget _note(
    HealthWarning warning,
    MachineHealth health,
    List<HealthRow> rows,
  ) {
    final advice = adviceOn(
      warning,
      health,
      tilFull: switch (warning.about) {
        HealthPart.files => tilFull(rows, (row) => row.filesFree),
        HealthPart.database => tilFull(rows, (row) => row.databaseFree),
        _ => null,
      },
    );
    final isUrgent = warning.level == HealthState.act;
    return Note(
      key: ValueKey(warning.id),
      icon: isUrgent ? Icons.warning_amber_rounded : Icons.info_outline,
      isError: isUrgent,
      title: advice.title,
      text: advice.text,
    );
  }

  static List<Widget> _cards(MachineHealth health) => [
    HealthCard.space(
      health.isSameDisk ? 'Files and database' : 'Files',
      health.files,
      write: diskText,
    ),
    if (!health.isSameDisk)
      HealthCard.space(
        'Database',
        health.database,
        write: diskText,
        more: ', on its own disk',
      ),
    HealthCard.space('Memory', health.memory, write: memoryText),
    switch (health.processor) {
      (:final used, :final state) => HealthCard(
        title: 'Processor',
        value: '${used.round()}% busy',
        detail: 'Now',
        part: used / 100,
        state: state,
      ),
      null => const HealthCard.unknown('Processor'),
    },
    switch (health.network) {
      (:final sent, received: _, :final most?, :final state) => HealthCard(
        title: 'Upload',
        value: rateText(sent),
        detail: 'Of ${numberText(most * 8 / 1e6)} that your line can send',
        part: sent / max(most, 1),
        state: state,
      ),
      (:final sent, received: _, most: null, state: _) => HealthCard(
        title: 'Upload',
        value: rateText(sent),
        detail: 'To be warned, set NULL9_UPLOAD_MBPS',
      ),
      null => const HealthCard.unknown('Upload'),
    },
    HealthCard(
      title: 'In calls',
      value: health.people == 1 ? '1 person' : '${health.people} people',
      detail: health.streams == 1 ? '1 stream' : '${health.streams} streams',
    ),
  ];

  /// How the nightly backups do.
  List<Widget> _backups(BuildContext context, MachineHealth health) {
    const title = SectionTitle('Backups');
    final backups = health.backups;
    if (backups == null) {
      return const [
        title,
        Note(
          title: 'Nightly backups are off.',
          text:
              "To turn them on, go to your server's deploy folder and run "
              './backups.sh on.',
        ),
      ];
    }
    String when(DateTime? time) =>
        time == null ? 'Never' : dateText(context, time);
    final (:last, :lastTest, :copy, :lostFiles) = (
      last: backups.last,
      lastTest: backups.lastTest,
      copy: backups.copy,
      lostFiles: backups.lostFiles,
    );
    return [
      title,
      if (lostFiles > 0)
        Note(
          icon: Icons.warning_amber_rounded,
          title: lostFiles == 1
              ? 'The server lost a shared file.'
              : 'The server lost $lostFiles shared files.',
          text:
              'Its disk may be failing. If an earlier backup had what is '
              'missing, restore.sh brings it back.',
        ),
      _grid([
        HealthCard(
          title: 'Last good backup',
          value: when(last),
          detail: 'One each night',
          state: health.stateOf(const {HealthPart.backup}),
        ),
        HealthCard(
          title: 'Last good test',
          value: when(lastTest),
          detail: 'Restores one each week, to see that it works',
          state: health.stateOf(const {HealthPart.backupTest}),
        ),
        if (copy == null)
          const HealthCard(
            title: 'Second folder',
            value: 'None',
            detail: 'A broken disk takes the backups with it',
          )
        else
          HealthCard(
            title: 'Second folder',
            value: when(copy.last),
            detail: 'The last backup that got there',
            state: health.stateOf(const {HealthPart.backupCopy}),
          ),
      ]),
      const Muted(
        'What people delete stays in backups for up to 4 weeks, unless you '
        'changed that. The key for two-factor sign-in is in no backup: keep a '
        'copy of secrets/two-factor-key yourself.',
      ),
    ];
  }

  static Widget _grid(List<Widget> cards) => LayoutBuilder(
    builder: (context, box) {
      final columns = box.maxWidth >= 660
          ? 3
          : box.maxWidth >= 440
          ? 2
          : 1;
      return Column(
        spacing: 12,
        children: [
          for (var i = 0; i < cards.length; i += columns)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  for (var j = i; j < i + columns; j++)
                    Expanded(child: cards.elementAtOrNull(j) ?? const Row()),
                ],
              ),
            ),
        ],
      );
    },
  );
}

/// For the first minute after the server started.
class _FirstLook extends StatelessWidget {
  const _FirstLook();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(28),
    decoration: BoxDecoration(
      border: Border.all(color: context.palette.line),
      borderRadius: context.palette.corners,
    ),
    child: const Column(
      spacing: 8,
      children: [
        Icon(Icons.schedule, size: 30),
        SectionTitle('Looking for the first time'),
        Muted('The numbers come within a minute.', size: 15),
      ],
    ),
  );
}
