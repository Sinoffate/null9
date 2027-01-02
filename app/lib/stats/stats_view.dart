import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../screens/menu_parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/covered.dart';
import '../theme/palette.dart';
import 'longest_calls.dart';
import 'models.dart';
import 'most_played.dart';
import 'stats_parts.dart';
import 'stats_terms.dart';

/// The stats of the server on screen, or what is counted for someone who has not joined in.
class StatsView extends StatefulWidget {
  const StatsView({
    super.key,
    required this.session,
    required this.onChangeGames,
    this.hasBar = false,
  });

  final Session session;

  /// Opens the setting that shows others which game this person plays.
  final VoidCallback onChangeGames;

  /// Whether the month is above the numbers, and the button to join in a bar below, instead of
  /// beside the title.
  final bool hasBar;

  @override
  State<StatsView> createState() => _StatsViewState();
}

class _StatsViewState extends State<StatsView> {
  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    final serverId = _session.serverId;
    if (serverId == null) return;
    // It tells those who listen, and they may be building now.
    scheduleMicrotask(() => unawaited(_session.stats.load(serverId)));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _session,
      _session.stats,
      _session.games?.settings,
    ]),
    builder: (context, _) {
      final serverId = _session.serverId;
      if (serverId == null) return const SizedBox.shrink();
      final stats = _session.stats;
      return switch (stats.hasJoined(serverId)) {
        false => _before(context, serverId),
        true => _month(context, serverId),
        null when stats.problemOf(serverId) == null => const Center(
          child: Text('Loading the stats…'),
        ),
        null => ListView(
          padding: context.palette.page(top: 16),
          children: [_notLoaded(serverId)],
        ),
      };
    },
  );

  Widget _before(BuildContext context, String serverId) {
    final palette = context.palette;
    final page = ListView(
      padding: palette.page(top: 16),
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 18,
              children: [
                const PageHeading('See what your group did together'),
                const StatsTerms(),
                if (!widget.hasBar)
                  JoinStatsButton(
                    session: _session,
                    serverId: serverId,
                    beside: Text(
                      'You can leave at any time.',
                      style: TextStyle(fontSize: 15, color: palette.muted),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
    if (!widget.hasBar) return page;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: page),
        Container(
          padding: EdgeInsets.symmetric(
            horizontal: palette.inset,
            vertical: 12,
          ),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: palette.line)),
          ),
          child: JoinStatsButton(
            session: _session,
            serverId: serverId,
            isWide: true,
          ),
        ),
      ],
    );
  }

  Widget _notLoaded(String serverId) => _Instead(
    icon: Icons.warning_amber_rounded,
    title: 'The stats could not be loaded',
    text: _session.stats.problemOf(serverId)!.message,
    action: OutlinedButton.icon(
      onPressed: () => unawaited(_session.stats.reload(serverId)),
      icon: const Icon(Icons.refresh),
      label: const Text('Try again'),
    ),
  );

  Widget _month(BuildContext context, String serverId) {
    final palette = context.palette;
    final book = _session.stats;
    final stats = book.of(serverId);
    return ListView(
      padding: palette.page(top: 16),
      children: [
        if (widget.hasBar) ...[
          StatsButtons(session: _session, isBar: true),
          const SizedBox(height: 12),
        ],
        if (book.problemOf(serverId) != null)
          _notLoaded(serverId)
        else if (stats == null)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(28),
              child: Text('Loading the stats…'),
            ),
          )
        else
          ..._numbers(context, stats),
      ],
    );
  }

  List<Widget> _numbers(BuildContext context, GroupStats stats) {
    final palette = context.palette;
    final hasNumbers =
        stats.hours != null || stats.ownMinutes > 0 || stats.games.isNotEmpty;
    final isNew =
        !hasNumbers && stats.calls.isEmpty && stats.months.length <= 1;
    final calls = LongestCalls(session: _session, calls: stats.calls);
    if (isNew) {
      return const [
        _Instead(
          icon: Icons.bar_chart,
          title: 'Nothing to count yet',
          text:
              'It starts once a second person has joined in and you are in a '
              'call together.',
        ),
      ];
    }
    final played = MostPlayed(
      games: stats.games,
      month: monthName(stats.month),
      onChange: _countsGames ? null : widget.onChangeGames,
    );
    const gap = SizedBox(height: 14);
    return [
      if (hasNumbers) ...[
        _hours(stats),
        gap,
        LayoutBuilder(
          builder: (context, box) {
            final isWide =
                box.maxWidth >= MediaQuery.textScalerOf(context).scale(720);
            if (!isWide || stats.calls.isEmpty) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [played, if (stats.calls.isNotEmpty) calls],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Expanded(flex: 8, child: played),
                Expanded(flex: 7, child: calls),
              ],
            );
          },
        ),
      ] else ...[
        // Others may have been in calls. The server does not tell.
        _Instead(
          icon: Icons.bar_chart,
          title: 'Nothing to show for ${monthInWords(stats.month)}',
          text: stats.months.length > 1
              ? 'Use the arrows for another month.'
              : 'The hours show once you are in a call with someone who '
                    'joined in.',
        ),
        if (stats.calls.isNotEmpty) ...[gap, calls],
      ],
      gap,
      Text(
        'It counts only people who joined in, and only while at least two of '
        'them are in a call. The hours of the group and of games are rounded.',
        style: TextStyle(fontSize: 15, color: palette.muted),
      ),
    ];
  }

  /// Whether this computer shows a game to others. Where it can't know, nothing says that
  /// games are missing.
  bool get _countsGames {
    final games = _session.games;
    return games == null || games.isOn && games.pickedCount > 0;
  }

  Widget _hours(GroupStats stats) {
    final minutes = stats.ownMinutes;
    final own = Covered(
      what: 'Your hours',
      child: minutes > 0 && minutes < 60
          ? _Number(
              title: 'You. Only you see this',
              number: '$minutes',
              unit: minutes == 1 ? 'minute' : 'minutes',
            )
          : _Number(
              title: 'You. Only you see this',
              number: '${minutes ~/ 60}',
              unit: minutes ~/ 60 == 1 ? 'hour' : 'hours',
            ),
    );
    final hours = stats.hours;
    if (hours == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          const _Instead(
            icon: Icons.bar_chart,
            title: 'Not enough people yet',
            text:
                'The hours of the group show once three people were counted '
                'in a month. You still see your own.',
          ),
          own,
        ],
      );
    }
    final everyone = _Number(
      title: hours == 0 ? 'Everyone' : 'Everyone, about',
      number: hours == 0 ? 'under 10' : '$hours',
      unit: 'hours',
    );
    return LayoutBuilder(
      builder: (context, box) =>
          box.maxWidth >= MediaQuery.textScalerOf(context).scale(340)
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Expanded(child: everyone),
                Expanded(child: own),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [everyone, own],
            ),
    );
  }
}

/// The month on screen with the way to others, and a menu. Shows nothing to someone who has
/// not joined in.
class StatsButtons extends StatelessWidget {
  const StatsButtons({super.key, required this.session, this.isBar = false});

  final Session session;

  /// Whether they take a line of their own, with the menu at its end.
  final bool isBar;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session, session.stats]),
    builder: (context, _) {
      final stats = session.stats;
      final serverId = session.serverId;
      if (serverId == null || stats.hasJoined(serverId) != true) {
        return const SizedBox.shrink();
      }
      Widget arrow(IconData icon, String tip, String? month) => IconButton(
        tooltip: tip,
        onPressed: month == null
            ? null
            : () => unawaited(stats.load(serverId, month: month)),
        icon: Icon(icon),
      );
      final month = stats.monthOf(serverId);
      final name = Semantics(
        liveRegion: true,
        child: Text(
          month == null ? '' : monthInWords(month),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
      );
      final back = arrow(
        Icons.chevron_left,
        'Previous month',
        stats.earlier(serverId),
      );
      final forward = arrow(
        Icons.chevron_right,
        'Next month',
        stats.later(serverId),
      );
      return Row(
        mainAxisSize: isBar ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (isBar)
            Expanded(
              child: Row(
                children: [
                  back,
                  Flexible(child: name),
                  forward,
                ],
              ),
            )
          else ...[
            back,
            name,
            forward,
            const SizedBox(width: 12),
          ],
          MenuAnchor(
            menuChildren: [
              MenuRow(
                icon: Icons.info_outline,
                text: 'What is counted',
                onPressed: () => unawaited(
                  showStatsTerms(context, session, serverId, asks: false),
                ),
              ),
              const MenuLine(),
              MenuRow(
                icon: Icons.logout,
                text: 'Leave the stats…',
                isHarmful: true,
                onPressed: () =>
                    unawaited(leaveStats(context, session, serverId)),
              ),
            ],
            builder: (context, menu, _) => IconButton(
              tooltip: 'Stats options',
              onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              icon: const Icon(Icons.more_horiz),
            ),
          ),
        ],
      );
    },
  );
}

class _Number extends StatelessWidget {
  const _Number({
    required this.title,
    required this.number,
    required this.unit,
  });

  final String title;
  final String number;
  final String unit;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: StatsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(fontSize: 14, color: context.palette.muted),
          ),
          Wrap(
            spacing: 5,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              Text(number, style: context.palette.heading(28)),
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(unit, style: const TextStyle(fontSize: 16)),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// A framed message where the numbers would be.
class _Instead extends StatelessWidget {
  const _Instead({
    required this.icon,
    required this.title,
    required this.text,
    this.action,
  });

  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Column(
        spacing: 12,
        children: [
          Icon(icon, size: 30),
          Text(title, textAlign: TextAlign.center, style: palette.heading(18)),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, color: palette.muted),
          ),
          ?action,
        ],
      ),
    );
  }
}
