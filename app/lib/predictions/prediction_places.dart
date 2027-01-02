import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart' show Muted;
import '../pick_ban/pick_ban_words.dart' show shortTime;
import '../screens/call_places.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import 'ask_window.dart';
import 'prediction.dart';
import 'prediction_card.dart';
import 'predictions.dart';

// Where predictions stand in the app.

/// The one in a call, or beside a stream if [place] names one.
Prediction? predictionAt(Session session, PredictionPlace place) =>
    switch (place.streamId) {
      final streamId? => session.predictions.onStream(streamId),
      null => session.predictions.inCall(place.channelId),
    };

/// What changes the cards.
Listenable predictionNews(Session session) =>
    Listenable.merge([session.predictions, session.liveStatus]);

/// The stream that this device sends in a channel.
String? _ownStreamIn(Session session, String channelId) =>
    switch (session.calls.watching.state.value.own) {
      final own? when own.channelId == channelId => own.streamId,
      _ => null,
    };

/// Why this person can't ask in a channel now. Null if they can.
String? whyNotAsk(Session session, String channelId) {
  final streamId = _ownStreamIn(session, channelId);
  final running = [
    session.predictions.inCall(channelId),
    if (streamId != null) session.predictions.onStream(streamId),
  ];
  if (running.any((one) => one != null && one.result == null)) {
    return 'One is running';
  }
  if (!(session.loadedChannel(channelId)?.may('send_messages') ?? false)) {
    return 'You may not write in this channel';
  }
  return null;
}

/// Opens the window to ask people in the call, on the own stream, or both.
Future<void> askIn(
  BuildContext context,
  Session session,
  String channelId, {
  required bool isInCall,
}) => askForPrediction(
  context,
  isInCall: isInCall,
  streamId: _ownStreamIn(session, channelId),
  ask: (asked) => session.predictions.ask(channelId, asked),
);

/// The card of a prediction, for the person of a [session].
class SessionPrediction extends StatelessWidget {
  const SessionPrediction({
    super.key,
    required this.session,
    required this.channelId,
    required this.prediction,
    this.isNamed = true,
    this.button,
  });

  final Session session;
  final String channelId;
  final Prediction prediction;

  /// Whether the card says that it is a prediction.
  final bool isNamed;

  /// Stands at the end of its first line.
  final Widget? button;

  @override
  Widget build(BuildContext context) {
    final channel = session.loadedChannel(channelId);
    return PredictionCard(
      predictions: session.predictions,
      prediction: prediction,
      me: session.account.id,
      nameOf: (id) => session.nameIn(channelId, id),
      mayGuess: channel?.may('send_messages') ?? false,
      mayCallOff: channel?.may('move_members') ?? false,
      isConnected: session.liveStatus.value.isConnected,
      isNamed: isNamed,
      button: button,
    );
  }
}

/// The card in a window of its own, for where there is no room for it.
Future<void> showPrediction(
  BuildContext context,
  Session session,
  PredictionPlace place,
) => showCallWindow(
  context,
  _PredictionWindow(session: session, place: place),
  keepsCall: true,
);

class _PredictionWindow extends StatelessWidget {
  const _PredictionWindow({required this.session, required this.place});

  final Session session;
  final PredictionPlace place;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session, predictionNews(session)]),
    builder: (context, _) {
      final prediction = predictionAt(session, place);
      if (prediction == null) {
        // It was put away, or the call or the stream is over.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted && (ModalRoute.isCurrentOf(context) ?? false)) {
            Navigator.pop(context);
          }
        });
      }
      return CallWindow(
        title: 'Prediction',
        children: [
          if (prediction != null)
            SessionPrediction(
              session: session,
              channelId: place.channelId,
              prediction: prediction,
              isNamed: false,
            ),
        ],
      );
    },
  );
}

/// Opens the prediction of a place. It is empty while there is none.
class PredictionOpener extends StatelessWidget {
  const PredictionOpener({
    super.key,
    required this.session,
    required this.place,
    this.color,
    this.onPressed,
  });

  final Session session;
  final PredictionPlace place;
  final Color? color;

  /// Opens it somewhere else than in a window.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.predictions,
    builder: (context, _) => switch (predictionAt(session, place)) {
      null => const SizedBox.shrink(),
      final prediction => PredictionSign(
        prediction: prediction,
        now: session.predictions.now,
        color: color,
        onPressed: onPressed ?? () => showPrediction(context, session, place),
      ),
    },
  );
}

/// The prediction of a place in the panel of the call or the own stream, whatever page is
/// open. It is large only while there is something to do for this person.
class PredictionPanel extends StatelessWidget {
  const PredictionPanel({
    super.key,
    required this.session,
    required this.place,
  });

  final Session session;
  final PredictionPlace place;

  /// Whether there is anything to show.
  static bool isNeeded(Session session, PredictionPlace place) {
    final one = predictionAt(session, place);
    if (one == null) return false;
    // The page of the stream has it already.
    if (one.streamId != null && session.thread?.root?.id == one.streamId) {
      return false;
    }
    return one.result == null ||
        one.own != null ||
        one.startedBy == session.account.id;
  }

  bool _waitsForMe(Prediction one) {
    if (one.result != null) return false;
    if (one.startedBy == session.account.id) {
      return one.isClosed && session.predictions.waiting(one) == null;
    }
    final channel = session.loadedChannel(place.channelId);
    return !one.isClosed &&
        one.own == null &&
        (channel?.may('send_messages') ?? false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.predictions,
    builder: (context, _) {
      final one = predictionAt(session, place);
      if (one == null || !isNeeded(session, place)) {
        return const SizedBox.shrink();
      }
      final palette = context.palette;
      if (!_waitsForMe(one)) {
        return Align(
          alignment: AlignmentDirectional.centerStart,
          heightFactor: 1,
          child: PredictionOpener(
            session: session,
            place: place,
            color: palette.listText,
          ),
        );
      }
      return Semantics(
        container: true,
        explicitChildNodes: true,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          decoration: BoxDecoration(
            color: palette.selection,
            borderRadius: palette.corners,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              EachSecond(
                now: session.predictions.now,
                builder: (context, now) {
                  final left = one.isClosed ? null : one.closesIn(now);
                  return Text(
                    one.isClosed
                        ? 'What happened?'
                        : left == null
                        ? 'Prediction'
                        : 'Prediction, ${shortTime(left)}',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: palette.listText,
                    ),
                  );
                },
              ),
              Text(
                StreamerScope.safeText(context, one.question),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: palette.listMuted),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () => showPrediction(context, session, place),
                child: const Text(
                  'Open',
                  semanticsLabel: 'Open the prediction',
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// The prediction of a stream above its [chat]. It folds into one line, and with little room it
/// is that line until someone opens it in place of the chat.
class PredictionAboveChat extends StatefulWidget {
  const PredictionAboveChat({
    super.key,
    required this.session,
    required this.channelId,
    required this.streamId,
    required this.chat,
  });

  final Session session;
  final String channelId;
  final String streamId;
  final Widget chat;

  @override
  State<PredictionAboveChat> createState() => _PredictionAboveChatState();
}

class _PredictionAboveChatState extends State<PredictionAboveChat> {
  /// What a card needs above the chat to be of any use.
  static const _leastCard = 240.0;

  /// What the person chose, and for which one.
  ({String id, bool isOpen})? _chosen;

  /// Keeps what they chose in the card while the room around it changes.
  final _card = GlobalKey();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: predictionNews(widget.session),
    builder: (context, _) => LayoutBuilder(builder: _build),
  );

  Widget _build(BuildContext context, BoxConstraints box) {
    final one = widget.session.predictions.onStream(widget.streamId);
    // Three messages and the field to write.
    final roomAbove = box.maxHeight - ReadingScope.room(context, 230);
    final hasRoom = roomAbove >= ReadingScope.room(context, _leastCard);
    final chosen = _chosen;
    final isOpen =
        one != null && (chosen?.id == one.id ? chosen!.isOpen : hasRoom);
    // Then it stands in place of the chat.
    final isAlone = isOpen && !hasRoom;
    return Stack(
      fit: StackFit.expand,
      children: [
        // The chat stays here, or what someone typed would be lost.
        Offstage(
          offstage: isAlone,
          child: ExcludeFocus(
            excluding: isAlone,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (one == null || isAlone)
                  const SizedBox.shrink()
                else if (isOpen)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: roomAbove),
                    child: _open(one),
                  )
                else
                  _line(one),
                Expanded(child: widget.chat),
              ],
            ),
          ),
        ),
        if (isAlone) Align(alignment: Alignment.topCenter, child: _open(one)),
      ],
    );
  }

  Widget _open(Prediction one) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
    child: SessionPrediction(
      key: _card,
      session: widget.session,
      channelId: widget.channelId,
      prediction: one,
      button: IconButton(
        tooltip: 'Fold the prediction',
        onPressed: () => setState(() => _chosen = (id: one.id, isOpen: false)),
        icon: const Icon(Icons.expand_less),
      ),
    ),
  );

  Widget _line(Prediction one) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
    child: Material(
      color: context.palette.panel,
      borderRadius: context.palette.corners,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => setState(() => _chosen = (id: one.id, isOpen: true)),
        child: Semantics(
          button: true,
          expanded: false,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              spacing: 8,
              children: [
                const Icon(predictionIcon, size: 20),
                Expanded(
                  child: EachSecond(
                    now: widget.session.predictions.now,
                    isOn: one.result == null,
                    builder: (context, now) => Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text(
                          'Prediction',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (signOf(one, now) case final sign?) Muted(sign),
                      ],
                    ),
                  ),
                ),
                const Icon(Icons.expand_more),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
