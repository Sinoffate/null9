import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../screens/call_places.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'models.dart';

const dailyMessageIcon = Icons.campaign_outlined;

extension DailyMessages on Session {
  /// The message of the day to show now. In a call it waits until the call is over.
  DailyMessage? get waitingMessage =>
      callChannel == null ? welcomes.newMessageOf(serverId) : null;
}

/// "Mako, today", or with a date for other days.
String _byline(BuildContext context, DailyMessage message) {
  final day = DateUtils.isSameDay(message.createdAt, DateTime.now())
      ? 'today'
      : MaterialLocalizations.of(context).formatMediumDate(message.createdAt);
  return '${message.authorName}, $day';
}

/// The message of the day that this person has not seen, until they put it away. Takes no
/// room if there is none.
class DailyMessageCard extends StatelessWidget {
  const DailyMessageCard({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final serverId = session.serverId;
    final message = session.waitingMessage;
    if (serverId == null || message == null) return const SizedBox.shrink();
    return _Card(
      key: ValueKey(message.id),
      message: message,
      onDone: () => session.welcomes.putAway(serverId, message),
    );
  }
}

class _Card extends StatefulWidget {
  const _Card({super.key, required this.message, required this.onDone});

  final DailyMessage message;
  final VoidCallback onDone;

  @override
  State<_Card> createState() => _CardState();
}

class _CardState extends State<_Card> {
  static const _lines = 3;
  static const _style = TextStyle(fontSize: 16, height: 1.45);

  /// Whether all of a long text is there.
  bool _isOpen = false;

  String get _text => StreamerScope.safeText(context, widget.message.text);

  bool _isLong(BuildContext context, double width) {
    final painter = TextPainter(
      text: TextSpan(
        text: _text,
        style: DefaultTextStyle.of(context).style.merge(_style),
      ),
      maxLines: _lines,
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width);
    final isLong = painter.didExceedMaxLines;
    painter.dispose();
    return isLong;
  }

  Widget _words(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            StreamerScope.safeText(context, widget.message.heading),
            style: context.palette.heading(18),
          ),
        ),
        if (widget.message.text.isNotEmpty)
          Text(
            _text,
            style: _style,
            maxLines: _isOpen ? null : _lines,
            overflow: _isOpen ? null : TextOverflow.ellipsis,
          ),
        if (!_isOpen && _isLong(context, box.maxWidth))
          TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () => setState(() => _isOpen = true),
            child: const Text('Read all of it'),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final done = OutlinedButton(
      onPressed: widget.onDone,
      child: const Text('Got it'),
    );
    return Padding(
      padding: palette.notice,
      child: Semantics(
        container: true,
        liveRegion: true,
        child: ConstrainedBox(
          // The messages and the box for writing stay in sight.
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.35,
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            decoration: BoxDecoration(
              color: palette.panel,
              border: Border.all(color: palette.line),
              borderRadius: palette.corners,
            ),
            child: LayoutBuilder(
              builder: (context, box) {
                final isWide =
                    box.maxWidth >= MediaQuery.textScalerOf(context).scale(520);
                final words = SingleChildScrollView(child: _words(context));
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    Wrap(
                      spacing: 12,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 8,
                          children: [
                            Icon(
                              dailyMessageIcon,
                              size: 18,
                              color: palette.muted,
                            ),
                            const Flexible(child: Muted('Message of the day')),
                          ],
                        ),
                        Muted(_byline(context, widget.message)),
                      ],
                    ),
                    Flexible(
                      child: isWide
                          ? Row(
                              spacing: 16,
                              children: [
                                Expanded(child: words),
                                done,
                              ],
                            )
                          : words,
                    ),
                    if (!isWide) done,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows the message of the day again, and counts as having seen it.
Future<void> showDailyMessage(BuildContext context, Session session) async {
  final serverId = session.serverId;
  final message = session.welcomes.messageOf(serverId);
  if (serverId == null || message == null) return;
  session.welcomes.putAway(serverId, message);
  await showCallWindow<void>(
    context,
    _DailyMessageWindow(message),
    keepsCall: true,
  );
}

class _DailyMessageWindow extends StatelessWidget {
  const _DailyMessageWindow(this.message);

  final DailyMessage message;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(StreamerScope.safeText(context, message.heading)),
    scrollable: true,
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Muted(_byline(context, message)),
          if (message.text.isNotEmpty)
            SelectableText(
              StreamerScope.safeText(context, message.text),
              style: _CardState._style,
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}
