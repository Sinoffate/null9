import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/live_updates.dart';
import '../call/watching.dart';
import '../state/session.dart';
import '../theme/palette.dart';

/// Stands in the panel of what this person streams, and says what viewers sent in the last
/// moments. Always there, so that nothing moves when someone reacts.
class OwnReactions extends StatelessWidget {
  const OwnReactions({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      session.streamReactions,
      session.calls.watching.state,
    ]),
    builder: (context, _) {
      final reactions = session.streamReactions;
      if (session.calls.watching.state.value.own
          case OwnShareState(:final channelId, streamId: final id?)
          when session.hasStreamReactions(channelId)) {
        final palette = context.palette;
        final isShown = reactions.isShown;
        return Row(
          children: [
            Expanded(
              child: isShown
                  ? _Latest(key: ValueKey(id), session: session, streamId: id)
                  : Text(
                      'Reactions are hidden',
                      style: TextStyle(fontSize: 14, color: palette.listMuted),
                    ),
            ),
            IconButton(
              color: palette.listText,
              iconSize: 20,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              tooltip: isShown ? 'Hide reactions' : 'Show reactions',
              onPressed: () => reactions.isShown = !isShown,
              icon: Icon(
                isShown
                    ? Icons.visibility_off_outlined
                    : Icons.add_reaction_outlined,
              ),
            ),
          ],
        );
      }
      return const SizedBox.shrink();
    },
  );
}

class _Latest extends StatefulWidget {
  const _Latest({super.key, required this.session, required this.streamId});

  final Session session;
  final String streamId;

  @override
  State<_Latest> createState() => _LatestState();
}

class _LatestState extends State<_Latest> {
  /// How long they count after the last one.
  static const _lasts = Duration(seconds: 10);

  /// How many different ones fit.
  static const _most = 4;

  final _counts = <String, int>{};
  late final StreamSubscription<void> _listening;
  Timer? _forgetting;

  @override
  void initState() {
    super.initState();
    _listening = widget.session.streamReactions
        .of(widget.streamId)
        .listen(_hear);
  }

  @override
  void dispose() {
    _forgetting?.cancel();
    unawaited(_listening.cancel());
    super.dispose();
  }

  void _hear(List<StreamReaction> all) {
    _forgetting?.cancel();
    _forgetting = Timer(_lasts, () => setState(_counts.clear));
    setState(() {
      for (final (:emoji, customId: _, :count) in all) {
        // Those that came last are the ones that are shown.
        _counts[emoji] = (_counts.remove(emoji) ?? 0) + count;
      }
      while (_counts.length > _most) {
        _counts.remove(_counts.keys.first);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Text(
      _counts.isEmpty
          ? 'No reactions right now'
          : [
              for (final MapEntry(key: emoji, value: count) in _counts.entries)
                '$emoji $count',
            ].join('   '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 14,
        color: _counts.isEmpty ? palette.listMuted : palette.listText,
      ),
    );
  }
}
