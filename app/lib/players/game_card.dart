import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'game_notices.dart';
import 'player_ask.dart';
import 'players_words.dart';

/// News about a game while Null9 is in front, with a button to join or to take a spot. It
/// never takes the keyboard, so that no Enter that was meant for something else joins a call.
class GameCard extends StatefulWidget {
  const GameCard({
    super.key,
    required this.session,
    required this.notice,
    required this.onAct,
    required this.onClose,
  });

  final Session session;
  final GameNotice notice;
  final VoidCallback onAct;
  final VoidCallback onClose;

  @override
  State<GameCard> createState() => _GameCardState();
}

class _GameCardState extends State<GameCard> {
  static const _stays = Duration(minutes: 1);

  late final Timer _end = Timer(_stays, widget.onClose);

  @override
  void initState() {
    super.initState();
    _end;
  }

  @override
  void dispose() {
    _end.cancel();
    super.dispose();
  }

  /// The call that someone would leave by joining.
  String? get _leaves {
    final notice = widget.notice;
    if (notice is! PlayersNotice || notice.voiceChannelId == null) return null;
    final call = widget.session.callChannel;
    return call == null || call.id == notice.voiceChannelId
        ? null
        : 'You are in ${call.name} now, and would leave it.';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (title, text) = gameNoticeText(
      widget.notice,
      hidesText: false,
      ownId: widget.session.account.id,
    );
    final action = actionOf(widget.notice);
    return Material(
      color: palette.panel,
      elevation: 8,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    Icon(playersIcon, size: 20, color: palette.text),
                    Expanded(
                      child: Semantics(
                        container: true,
                        liveRegion: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              StreamerScope.safeText(context, title),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              StreamerScope.safeText(
                                context,
                                [text, ?_leaves].join(' '),
                              ),
                              style: TextStyle(
                                fontSize: 15,
                                color: palette.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 10,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: widget.onClose,
                  child: const Text('Not now'),
                ),
                FilledButton(
                  onPressed: widget.onAct,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      if (action == 'Join')
                        const Icon(Icons.volume_up_outlined, size: 20),
                      Flexible(child: Text(action)),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
